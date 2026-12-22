//! Signet core: one static library holding the device layer (idevice's C API,
//! re-exported untouched) and the IPA re-signing routine below.

pub use idevice_ffi::*;

use std::ffi::{c_char, c_void, CStr, CString};
use std::fs;
use std::io::{self, Read};
use std::os::unix::fs::PermissionsExt;
use std::path::{Component, Path, PathBuf};

use anyhow::{anyhow, bail, Context, Result};
use apple_codesign::{cryptography::parse_pfx_data, AppleCodesignError, BundleSigner, SettingsScope, SigningSettings};
use plist::{Dictionary, Value};

/// Re-signs an IPA. Returns an optional note for the user (for example, removed extensions).
pub fn sign_ipa(
    input: &Path,
    output: &Path,
    work: &Path,
    p12: &[u8],
    password: &str,
    profile: &[u8],
    progress: &dyn Fn(f64),
) -> Result<Option<String>> {
    let root = work.join("ipa");
    fs::create_dir_all(&root)?;
    extract(input, &root, &|f| progress(f * 0.25))?;

    let app = fs::read_dir(root.join("Payload"))
        .context("The IPA has no Payload folder.")?
        .filter_map(|e| e.ok().map(|e| e.path()))
        .find(|p| p.extension().is_some_and(|x| x == "app") && p.is_dir())
        .ok_or_else(|| anyhow!("No app was found inside this IPA."))?;

    let profile_plist = profile_plist(profile)?;
    let team = profile_plist
        .get("TeamIdentifier")
        .and_then(Value::as_array)
        .and_then(|a| a.first())
        .and_then(Value::as_string)
        .ok_or_else(|| anyhow!("The provisioning profile has no team identifier."))?
        .to_string();
    let profile_entitlements = profile_plist
        .get("Entitlements")
        .and_then(Value::as_dictionary)
        .ok_or_else(|| anyhow!("The provisioning profile has no entitlements."))?;
    let pattern = profile_entitlements
        .get("application-identifier")
        .and_then(Value::as_string)
        .and_then(|s| s.split_once('.').map(|(_, rest)| rest.to_string()))
        .unwrap_or_else(|| "*".into());

    let info = bundle_info(&app)?;
    let main_id = string(&info, "CFBundleIdentifier")?;
    if !covers(&pattern, &main_id) {
        bail!("Your profile covers {pattern}, not {main_id}.");
    }
    if is_encrypted(&app.join(string(&info, "CFBundleExecutable")?))? {
        bail!("This app is App Store encrypted and can't be re-signed. Use a build you exported yourself.");
    }

    // Things a development profile can't carry.
    let _ = fs::remove_file(root.join("iTunesMetadata.plist"));
    for name in ["Watch", "com.apple.WatchPlaceholder", "SC_Info"] {
        let _ = fs::remove_dir_all(app.join(name));
    }

    // An empty certificate means an unkeyed (ad-hoc) seal; only the host-side tests use that.
    let identity = if p12.is_empty() {
        None
    } else {
        Some(parse_pfx_data(p12, password).map_err(|e| match e {
            AppleCodesignError::PfxBadPassword => anyhow!("That password doesn't unlock the certificate."),
            other => anyhow!("The certificate couldn't be read ({other}). Export it from Keychain Access as .p12."),
        })?)
    };
    let mut settings = SigningSettings::default();
    if let Some((certificate, key)) = &identity {
        settings.set_signing_key(key, certificate.clone());
    }
    settings.chain_apple_certificates();
    settings.set_team_id(&team);
    settings.set_entitlements_xml(SettingsScope::Main, entitlements_xml(profile_entitlements, &team, &main_id)?)?;
    fs::write(app.join("embedded.mobileprovision"), profile)?;

    // App extensions are signed with their own identifier; ones the profile can't cover are removed.
    let mut removed = Vec::new();
    let extensions: Vec<PathBuf> = walkdir::WalkDir::new(&app)
        .min_depth(1)
        .into_iter()
        .filter_map(|e| e.ok())
        .filter(|e| e.file_type().is_dir() && e.path().extension().is_some_and(|x| x == "appex"))
        .map(|e| e.into_path())
        .collect();
    for extension in extensions {
        let id = bundle_info(&extension).and_then(|i| string(&i, "CFBundleIdentifier"));
        match id {
            Ok(id) if covers(&pattern, &id) => {
                let relative = extension.strip_prefix(&app)?.to_string_lossy().into_owned();
                settings.set_entitlements_xml(SettingsScope::Path(relative), entitlements_xml(profile_entitlements, &team, &id)?)?;
                fs::write(extension.join("embedded.mobileprovision"), profile)?;
            }
            _ => {
                removed.push(extension.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default());
                fs::remove_dir_all(&extension)?;
            }
        }
    }

    progress(0.3);
    let mut signer = BundleSigner::new_from_path(&app).map_err(|e| anyhow!("Signing failed: {e}"))?;
    // Frameworks and extensions are bundles of their own and get their own seal.
    signer.collect_nested_bundles().map_err(|e| anyhow!("Signing failed: {e}"))?;
    signer.write_signed_bundle(&app, &settings).map_err(|e| anyhow!("Signing failed: {e}"))?;
    progress(0.8);

    archive(&root, output, &|f| progress(0.8 + f * 0.2))?;
    Ok((!removed.is_empty()).then(|| format!("Left out {} extension(s) your profile doesn't cover: {}.", removed.len(), removed.join(", "))))
}

fn profile_plist(profile: &[u8]) -> Result<Dictionary> {
    let find = |needle: &[u8], from: usize| profile[from..].windows(needle.len()).position(|w| w == needle).map(|p| p + from);
    let start = find(b"<?xml", 0).ok_or_else(|| anyhow!("The provisioning profile couldn't be read."))?;
    let end = find(b"</plist>", start).ok_or_else(|| anyhow!("The provisioning profile couldn't be read."))? + 8;
    Value::from_reader_xml(io::Cursor::new(&profile[start..end]))?
        .into_dictionary()
        .ok_or_else(|| anyhow!("The provisioning profile couldn't be read."))
}

fn bundle_info(bundle: &Path) -> Result<Dictionary> {
    Value::from_file(bundle.join("Info.plist"))
        .ok()
        .and_then(Value::into_dictionary)
        .ok_or_else(|| anyhow!("{} has no readable Info.plist.", bundle.file_name().unwrap_or_default().to_string_lossy()))
}

fn string(dict: &Dictionary, key: &str) -> Result<String> {
    dict.get(key).and_then(Value::as_string).map(str::to_string).ok_or_else(|| anyhow!("Info.plist is missing {key}."))
}

fn covers(pattern: &str, bundle_id: &str) -> bool {
    match pattern.strip_suffix('*') {
        Some(prefix) => bundle_id.starts_with(prefix),
        None => pattern == bundle_id,
    }
}

fn has_wildcard(value: &Value) -> bool {
    match value {
        Value::String(s) => s.contains('*'),
        Value::Array(a) => a.iter().any(has_wildcard),
        Value::Dictionary(d) => d.values().any(has_wildcard),
        _ => false,
    }
}

/// The profile's entitlements, made specific to one bundle. Wildcard grants are dropped
/// because a signature has to name exact values.
fn entitlements_xml(profile: &Dictionary, team: &str, bundle_id: &str) -> Result<String> {
    let app_id = format!("{team}.{bundle_id}");
    let mut out = Dictionary::new();
    for (key, value) in profile {
        if !has_wildcard(value) {
            out.insert(key.clone(), value.clone());
        }
    }
    out.insert("application-identifier".into(), Value::String(app_id.clone()));
    out.insert("com.apple.developer.team-identifier".into(), Value::String(team.into()));
    out.insert("keychain-access-groups".into(), Value::Array(vec![Value::String(app_id)]));
    let mut xml = Vec::new();
    Value::Dictionary(out).to_writer_xml(&mut xml)?;
    Ok(String::from_utf8(xml)?)
}

/// True when any slice of the executable is still FairPlay-encrypted.
fn is_encrypted(executable: &Path) -> Result<bool> {
    use goblin::mach::{load_command::CommandVariant, Mach, MachO, SingleArch};
    let data = fs::read(executable).context("The app's executable is missing.")?;
    let check = |m: &MachO| {
        m.load_commands.iter().any(|lc| match &lc.command {
            CommandVariant::EncryptionInfo32(e) => e.cryptid != 0,
            CommandVariant::EncryptionInfo64(e) => e.cryptid != 0,
            _ => false,
        })
    };
    Ok(match Mach::parse(&data).map_err(|_| anyhow!("The app's executable isn't a valid binary."))? {
        Mach::Binary(m) => check(&m),
        Mach::Fat(fat) => fat.into_iter().any(|arch| matches!(arch, Ok(SingleArch::MachO(m)) if check(&m))),
    })
}

/// Resolves `..` and `.` without touching the filesystem.
fn normalize(path: &Path) -> PathBuf {
    let mut out = PathBuf::new();
    for part in path.components() {
        match part {
            Component::ParentDir => {
                out.pop();
            }
            Component::CurDir => {}
            other => out.push(other),
        }
    }
    out
}

fn extract(ipa: &Path, root: &Path, progress: &dyn Fn(f64)) -> Result<()> {
    let mut zip = zip::ZipArchive::new(fs::File::open(ipa)?).map_err(|_| anyhow!("This file isn't a valid IPA."))?;
    let count = zip.len().max(1);
    for index in 0..zip.len() {
        let mut entry = zip.by_index(index)?;
        let relative = entry.enclosed_name().ok_or_else(|| anyhow!("The IPA contains an unsafe path."))?;
        let target = root.join(&relative);
        if entry.is_dir() {
            fs::create_dir_all(&target)?;
        } else {
            if let Some(parent) = target.parent() {
                fs::create_dir_all(parent)?;
            }
            if entry.is_symlink() {
                let mut link = String::new();
                entry.read_to_string(&mut link)?;
                let resolved = normalize(&target.parent().unwrap_or(root).join(&link));
                if link.starts_with('/') || !resolved.starts_with(root) {
                    bail!("The IPA contains a link that points outside the app.");
                }
                std::os::unix::fs::symlink(&link, &target)?;
            } else {
                io::copy(&mut entry, &mut fs::File::create(&target)?)?;
                let mode = entry.unix_mode().unwrap_or(0o644) & 0o777;
                fs::set_permissions(&target, fs::Permissions::from_mode(mode | 0o600))?;
            }
        }
        if index % 64 == 0 {
            progress(index as f64 / count as f64);
        }
    }
    Ok(())
}

fn archive(root: &Path, ipa: &Path, progress: &dyn Fn(f64)) -> Result<()> {
    use zip::write::SimpleFileOptions;
    let entries: Vec<_> = walkdir::WalkDir::new(root).min_depth(1).sort_by_file_name().into_iter().collect::<std::result::Result<_, _>>()?;
    let mut zip = zip::ZipWriter::new(fs::File::create(ipa)?);
    let count = entries.len().max(1);
    for (index, entry) in entries.iter().enumerate() {
        let name = entry.path().strip_prefix(root)?.to_string_lossy().replace('\\', "/");
        let meta = entry.path().symlink_metadata()?;
        let options = SimpleFileOptions::default()
            .compression_method(zip::CompressionMethod::Deflated)
            .compression_level(Some(1))
            .unix_permissions(meta.permissions().mode() & 0o777)
            .large_file(meta.len() >= u32::MAX as u64);
        if meta.file_type().is_symlink() {
            zip.add_symlink(name, fs::read_link(entry.path())?.to_string_lossy(), options)?;
        } else if meta.is_dir() {
            zip.add_directory(name, options)?;
        } else {
            zip.start_file(name, options)?;
            io::copy(&mut fs::File::open(entry.path())?, &mut zip)?;
        }
        if index % 64 == 0 {
            progress(index as f64 / count as f64);
        }
    }
    zip.finish()?;
    Ok(())
}

// MARK: C API

/// See `include/signet.h`.
///
/// # Safety
/// All pointers must be valid for the lengths given; strings must be NUL-terminated.
#[no_mangle]
pub unsafe extern "C" fn signet_sign_ipa(
    input: *const c_char,
    output: *const c_char,
    work_dir: *const c_char,
    p12: *const u8,
    p12_len: usize,
    password: *const c_char,
    profile: *const u8,
    profile_len: usize,
    progress: Option<extern "C" fn(f64, *mut c_void)>,
    context: *mut c_void,
    out_message: *mut *mut c_char,
) -> i32 {
    let text = |p: *const c_char| CStr::from_ptr(p).to_string_lossy().into_owned();
    let (input, output, work, password) = (text(input), text(output), text(work_dir), text(password));
    let p12 = std::slice::from_raw_parts(p12, p12_len);
    let profile = std::slice::from_raw_parts(profile, profile_len);
    let report = |fraction: f64| {
        if let Some(callback) = progress {
            callback(fraction, context)
        }
    };
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        sign_ipa(Path::new(&input), Path::new(&output), Path::new(&work), p12, &password, profile, &report)
    }))
    .unwrap_or_else(|_| Err(anyhow!("Signing stopped unexpectedly.")));
    let (code, message) = match result {
        Ok(note) => (0, note),
        Err(error) => (1, Some(format!("{error:#}"))),
    };
    if !out_message.is_null() {
        *out_message = message.and_then(|m| CString::new(m).ok()).map_or(std::ptr::null_mut(), CString::into_raw);
    }
    code
}

/// # Safety
/// `string` must come from this library, or be NULL.
#[no_mangle]
pub unsafe extern "C" fn signet_string_free(string: *mut c_char) {
    if !string.is_null() {
        drop(CString::from_raw(string));
    }
}

// MARK: Pairing
//
// idevice derives the host identifier from the host *name*, so every pairing made under
// the name "Signet" would share one identifier while using a new key each time. A phone
// that kept an older key for that identifier then rejects the new record at reconnect.
// These routines are the same flow with a random identifier per attempt.

use idevice::remote_pairing::{PairableHost, PairableHostInfo, RpPairingFile, RpPairingSocket};

pub struct SignetPairingHost {
    pairing_file: RpPairingFile,
    host_info: PairableHostInfo,
}

unsafe fn put_error(out: *mut *mut c_char, message: String) -> i32 {
    if !out.is_null() {
        *out = CString::new(message).map_or(std::ptr::null_mut(), CString::into_raw);
    }
    1
}

unsafe fn put_bytes(mut bytes: Vec<u8>, out: *mut *mut u8, out_len: *mut usize) {
    bytes.shrink_to_fit();
    *out_len = bytes.len();
    *out = bytes.as_mut_ptr();
    std::mem::forget(bytes);
}

/// Creates a pairing identity. `out_txt` receives an XML plist dictionary of the Bonjour TXT
/// records to publish under the service name `out_service_id`.
///
/// # Safety
/// `name` must be a NUL-terminated string and every out-pointer must be valid.
#[no_mangle]
pub unsafe extern "C" fn signet_pairing_prepare(
    name: *const c_char,
    out_host: *mut *mut SignetPairingHost,
    out_service_id: *mut *mut c_char,
    out_txt: *mut *mut u8,
    out_txt_len: *mut usize,
    out_error: *mut *mut c_char,
) -> i32 {
    let name = CStr::from_ptr(name).to_string_lossy().into_owned();
    let mut pairing_file = RpPairingFile::generate(&name);
    pairing_file.identifier = uuid::Uuid::new_v4().to_string();
    let host_info = PairableHostInfo::generate(name, "Mac17,7");
    let mut records = Dictionary::new();
    for (key, value) in host_info.mdns_txt_records(&pairing_file.identifier) {
        records.insert(key, Value::String(value));
    }
    let mut txt = Vec::new();
    if let Err(e) = Value::Dictionary(records).to_writer_xml(&mut txt) {
        return put_error(out_error, format!("Couldn't prepare pairing ({e})."));
    }
    let Ok(service_id) = CString::new(pairing_file.identifier.clone()) else {
        return put_error(out_error, "Couldn't prepare pairing.".into());
    };
    put_bytes(txt, out_txt, out_txt_len);
    *out_service_id = service_id.into_raw();
    *out_host = Box::into_raw(Box::new(SignetPairingHost { pairing_file, host_info }));
    0
}

/// Runs the pairing handshake on a connected socket. Blocks until it succeeds or fails.
/// On success `out_record` receives the pairing record to store.
///
/// # Safety
/// `host` must come from `signet_pairing_prepare`; `fd` must be a connected TCP socket.
#[no_mangle]
pub unsafe extern "C" fn signet_pairing_accept(
    host: *mut SignetPairingHost,
    fd: i32,
    on_code: Option<extern "C" fn(*const c_char, *mut c_void)>,
    context: *mut c_void,
    out_record: *mut *mut u8,
    out_record_len: *mut usize,
    out_error: *mut *mut c_char,
) -> i32 {
    use std::os::fd::FromRawFd;
    struct Context(*mut c_void);
    unsafe impl Send for Context {}

    let host = &*host;
    let host_info = host.host_info.clone();
    let mut pairing_file = host.pairing_file.clone();
    let context = Context(context);
    let runtime = match tokio::runtime::Builder::new_current_thread().enable_all().build() {
        Ok(runtime) => runtime,
        Err(e) => return put_error(out_error, format!("Couldn't start pairing ({e}).")),
    };
    let result = runtime.block_on(async move {
        let duplicate = libc::dup(fd);
        if duplicate < 0 {
            return Err(format!("{}", io::Error::last_os_error()));
        }
        let stream = std::net::TcpStream::from_raw_fd(duplicate);
        stream.set_nonblocking(true).map_err(|e| e.to_string())?;
        let stream = tokio::net::TcpStream::from_std(stream).map_err(|e| e.to_string())?;
        let mut pairable = PairableHost::new(RpPairingSocket::new_device(stream), host_info);
        pairable
            .accept(&mut pairing_file, move |code| async move {
                let context = context;
                if let (Some(callback), Ok(code)) = (on_code, CString::new(code)) {
                    callback(code.as_ptr(), context.0);
                }
            })
            .await
            .map_err(|e| format!("{e:?}"))?;
        Ok(pairing_file.to_bytes())
    });
    match result {
        Ok(record) => {
            put_bytes(record, out_record, out_record_len);
            0
        }
        Err(e) => put_error(out_error, e),
    }
}

/// # Safety
/// `host` must come from `signet_pairing_prepare`, or be NULL.
#[no_mangle]
pub unsafe extern "C" fn signet_pairing_free(host: *mut SignetPairingHost) {
    if !host.is_null() {
        drop(Box::from_raw(host));
    }
}

/// # Safety
/// `data`/`len` must be a buffer handed out by this library, or NULL.
#[no_mangle]
pub unsafe extern "C" fn signet_data_free(data: *mut u8, len: usize) {
    if !data.is_null() {
        drop(Vec::from_raw_parts(data, len, len));
    }
}
