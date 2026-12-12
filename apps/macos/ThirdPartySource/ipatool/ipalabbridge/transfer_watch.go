package main

/*
#include "transfer_cancel.h"
*/
import "C"

import (
	"context"
	"time"
)

const transferCancelPollInterval = 200 * time.Millisecond

func resetTransferCancellation() {
	C.ipalab_transfer_cancel_reset()
}

func requestTransferCancellation() {
	C.ipalab_transfer_cancel_request()
}

func transferCancellationRequested() bool {
	return C.ipalab_transfer_cancel_requested() != 0
}

//export IPAToolResetTransferCancellation
func IPAToolResetTransferCancellation() {
	resetTransferCancellation()
}

//export IPAToolCancelTransfer
func IPAToolCancelTransfer() {
	requestTransferCancellation()
}

func beginTransferCancellation() (context.Context, func()) {
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})

	go func() {
		ticker := time.NewTicker(transferCancelPollInterval)
		defer ticker.Stop()

		for {
			if transferCancellationRequested() {
				cancel()
				return
			}

			select {
			case <-done:
				return
			case <-ctx.Done():
				return
			case <-ticker.C:
			}
		}
	}()

	return ctx, func() {
		close(done)
		cancel()
	}
}
