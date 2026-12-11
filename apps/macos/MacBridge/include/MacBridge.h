#include <stdint.h>
char *IPAToolCall(char *request);
void IPAToolFree(char *allocation);
void IPAToolTransferProgress(int64_t *received, int64_t *total);
void ipalab_login_stage_set(int stage);
int ipalab_login_stage_get(void);
void ipalab_login_cancel_reset(void);
void ipalab_login_cancel_request(void);
int ipalab_login_cancel_requested(void);
void IPALabResetTestFlightProgress(void);
int IPALabTestFlightProgress(int64_t *received, int64_t *total);
