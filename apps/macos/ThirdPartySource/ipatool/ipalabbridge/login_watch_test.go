package main

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/majd/ipatool/v2/pkg/appstore"
)

func TestStoppedLoginNamesTheStalledStage(t *testing.T) {
	ctx, end := beginLogin()
	setLoginStage(loginStageCodes[appstore.LoginStageSAPSetup])
	end()

	reason, diagnostic, stopped := stoppedLogin(ctx)
	if !stopped || reason != "cancelled" || diagnostic != "login/cancelled stage=sap-setup" {
		t.Fatalf("got %v %q %q", stopped, reason, diagnostic)
	}

	setLoginStage(stageIdle)
}

func TestStoppedLoginIgnoresActiveSignIn(t *testing.T) {
	ctx, end := beginLogin()
	defer end()

	if _, _, stopped := stoppedLogin(ctx); stopped {
		t.Fatal("an active sign-in was reported as stopped")
	}
}

func TestDeadlineDiagnosticHasNoAccountData(t *testing.T) {
	ctx, cancel := context.WithDeadline(context.Background(), time.Now().Add(-time.Second))
	defer cancel()

	setLoginStage(loginStageCodes[appstore.LoginStageDeviceProof])
	reason, diagnostic, stopped := stoppedLogin(ctx)
	setLoginStage(stageIdle)

	if !stopped || reason != "timeout" || !strings.HasPrefix(diagnostic, "login/timeout stage=device-proof limit=") || strings.Contains(diagnostic, "@") {
		t.Fatalf("got %v %q %q", stopped, reason, diagnostic)
	}
}

func TestEveryReportedStageHasAName(t *testing.T) {
	for stage, code := range loginStageCodes {
		if code <= stageEngineCheck || code >= len(loginStageNames) || loginStageNames[code] != stage {
			t.Fatalf("stage %q maps to %d", stage, code)
		}
	}
}
