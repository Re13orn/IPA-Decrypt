#ifndef IPALAB_LOGIN_PROGRESS_H
#define IPALAB_LOGIN_PROGRESS_H

void ipalab_login_stage_set(int stage);
int ipalab_login_stage_get(void);
void ipalab_login_cancel_reset(void);
void ipalab_login_cancel_request(void);
int ipalab_login_cancel_requested(void);

#endif
