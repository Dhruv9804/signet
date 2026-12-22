#ifndef SIGNET_H
#define SIGNET_H
#include <stddef.h>
#include <stdint.h>

/// Re-signs the IPA at `input` with the given certificate (.p12 bytes + password) and
/// provisioning profile, writing a new IPA to `output`. `work_dir` must be an empty,
/// writable directory. Returns 0 on success. `out_message` receives an error message on
/// failure, or an optional note on success (may be NULL); free it with signet_string_free.
int32_t signet_sign_ipa(const char *input, const char *output, const char *work_dir,
                        const uint8_t *p12, size_t p12_len, const char *password,
                        const uint8_t *profile, size_t profile_len,
                        void (*progress)(double fraction, void *context), void *context,
                        char **out_message);

void signet_string_free(char *string);
void signet_data_free(uint8_t *data, size_t len);

/// Pairing with an identity that is unique per attempt. See Core/src/lib.rs.
typedef struct SignetPairingHost SignetPairingHost;
int32_t signet_pairing_prepare(const char *name, SignetPairingHost **out_host, char **out_service_id,
                               uint8_t **out_txt, size_t *out_txt_len, char **out_error);
int32_t signet_pairing_accept(SignetPairingHost *host, int32_t fd,
                              void (*on_code)(const char *code, void *context), void *context,
                              uint8_t **out_record, size_t *out_record_len, char **out_error);
void signet_pairing_free(SignetPairingHost *host);
#endif
