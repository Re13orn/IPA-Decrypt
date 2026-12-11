package appstore

import (
	"context"
	"fmt"
	"time"
)

// Sign-in stages reported through WithLoginProgress. Names are fixed and never
// carry account data, so a host may display them or put them in diagnostics.
const (
	LoginStageStoreBag          = "store-bag"
	LoginStageDeviceProof       = "device-proof"
	LoginStageSAPSetup          = "sap-setup"
	LoginStageAuthenticate      = "authenticate"
	LoginStageRetryWait         = "retry-wait"
	LoginStageStoreProvisioning = "store-provisioning"
)

type loginProgressKey struct{}

// WithLoginProgress reports the sign-in stage in progress. Hosts that run the
// device-proof engine under emulation use it to show that a slow sign-in is
// still advancing, and to name the stage when a deadline ends it.
func WithLoginProgress(ctx context.Context, report func(stage string)) context.Context {
	return context.WithValue(ctx, loginProgressKey{}, report)
}

func reportLoginStage(ctx context.Context, stage string) {
	if ctx == nil {
		return
	}

	if report, ok := ctx.Value(loginProgressKey{}).(func(string)); ok && report != nil {
		report(stage)
	}
}

// loginContext is the context of the sign-in in progress. It is set only while
// Login holds authStateMu, so request builders on that goroutine may read it.
func (t *appstore) loginContext() context.Context {
	if t.authContext != nil {
		return t.authContext
	}

	return context.Background()
}

// waitForRetry waits between authentication attempts. A cancellable sign-in
// stops waiting as soon as it is cancelled or reaches its deadline.
func waitForRetry(ctx context.Context, sleep func(time.Duration), delay time.Duration) error {
	if ctx == nil || ctx.Done() == nil {
		sleep(delay)

		return nil
	}

	reportLoginStage(ctx, LoginStageRetryWait)

	timer := time.NewTimer(delay)
	defer timer.Stop()

	select {
	case <-timer.C:
		reportLoginStage(ctx, LoginStageAuthenticate)

		return nil
	case <-ctx.Done():
		return fmt.Errorf("sign-in stopped while waiting to retry: %w", ctx.Err())
	}
}
