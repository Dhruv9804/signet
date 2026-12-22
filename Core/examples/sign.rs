// Host-side check: sign <in.ipa> <out.ipa> <work-dir> <p12> <password> <profile>
fn main() {
    let a: Vec<String> = std::env::args().collect();
    let p12 = std::fs::read(&a[4]).unwrap();
    let profile = std::fs::read(&a[6]).unwrap();
    match signet_core::sign_ipa(a[1].as_ref(), a[2].as_ref(), a[3].as_ref(), &p12, &a[5], &profile, &|_| {}) {
        Ok(note) => println!("OK note={note:?}"),
        Err(e) => { println!("ERR {e:#}"); std::process::exit(1) }
    }
}
