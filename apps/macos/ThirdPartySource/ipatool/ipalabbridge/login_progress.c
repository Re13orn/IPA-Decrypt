#include <stdatomic.h>

#include "login_progress.h"

static atomic_int login_stage;
static atomic_int login_cancel;

void ipalab_login_stage_set(int stage) { atomic_store(&login_stage, stage); }
int ipalab_login_stage_get(void) { return atomic_load(&login_stage); }
void ipalab_login_cancel_reset(void) { atomic_store(&login_cancel, 0); }
void ipalab_login_cancel_request(void) { atomic_store(&login_cancel, 1); }
int ipalab_login_cancel_requested(void) { return atomic_load(&login_cancel); }
