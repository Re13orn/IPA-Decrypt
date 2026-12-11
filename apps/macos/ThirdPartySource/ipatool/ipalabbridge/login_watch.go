package main

/*
#include "login_progress.h"
*/
import "C"

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/majd/ipatool/v2/pkg/appstore"
)

const (
	stageIdle             = 0
	stageWaitingForEngine = 1
	stageEngineCheck      = 2
)

var loginStageCodes = map[string]int{
	appstore.LoginStageStoreBag:          3,
	appstore.LoginStageDeviceProof:       4,
	appstore.LoginStageSAPSetup:          5,
	appstore.LoginStageAuthenticate:      6,
	appstore.LoginStageRetryWait:         7,
	appstore.LoginStageStoreProvisioning: 8,
}

var loginStageNames = [...]string{"idle", "waiting-for-engine", "engine-check", "store-bag", "device-proof",
	"sap-setup", "authenticate", "retry-wait", "store-provisioning"}

// loginDeadline bounds one sign-in request, including emulated device proof and
// SAP setup. Without it a stalled step left the apps waiting forever (#8).
// The Swift apps stop waiting 30 seconds after it; tests may shorten it.
var loginDeadline = 5 * time.Minute

const cancelPollInterval = 200 * time.Millisecond

func setLoginStage(code int) { C.ipalab_login_stage_set(C.int(code)) }

func loginStageName() string {
	code := int(C.ipalab_login_stage_get())
	if code >= 0 && code < len(loginStageNames) {
		return loginStageNames[code]
	}

	return "unknown"
}

// beginLogin returns the context for one sign-in. It ends at loginDeadline or
// as soon as the app requests cancellation through login_progress.c.
func beginLogin() (context.Context, func()) {
	ctx, cancel := context.WithTimeout(context.Background(), loginDeadline)
	ctx = appstore.WithLoginProgress(ctx, func(stage string) {
		if code, ok := loginStageCodes[stage]; ok {
			setLoginStage(code)
		}
	})

	done := make(chan struct{})
	go func() {
		ticker := time.NewTicker(cancelPollInterval)
		defer ticker.Stop()

		for {
			if C.ipalab_login_cancel_requested() != 0 {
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

// stoppedLogin reports a sign-in ended by its deadline or by the user. Call it
// before ending the context. The stage name is allowlisted and has no account data.
func stoppedLogin(ctx context.Context) (reason, diagnostic string, stopped bool) {
	switch {
	case errors.Is(ctx.Err(), context.DeadlineExceeded):
		return "timeout", fmt.Sprintf("login/timeout stage=%s limit=%ds", loginStageName(), int(loginDeadline/time.Second)), true
	case errors.Is(ctx.Err(), context.Canceled):
		return "cancelled", "login/cancelled stage=" + loginStageName(), true
	}

	return "", "", false
}
