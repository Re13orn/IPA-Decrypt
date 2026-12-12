#include <stdatomic.h>

#include "transfer_cancel.h"

static atomic_int transfer_cancel_requested;

void ipalab_transfer_cancel_reset(void) {
    atomic_store(&transfer_cancel_requested, 0);
}

void ipalab_transfer_cancel_request(void) {
    atomic_store(&transfer_cancel_requested, 1);
}

int ipalab_transfer_cancel_requested(void) {
    return atomic_load(&transfer_cancel_requested);
}
