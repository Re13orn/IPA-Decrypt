package appstore

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/majd/ipatool/v2/pkg/http"
)

func TestWaitForRetryStopsWhenSignInIsCancelled(t *testing.T) {
	var stages []string
	ctx, cancel := context.WithCancel(WithLoginProgress(context.Background(), func(stage string) {
		stages = append(stages, stage)
	}))
	cancel()

	started := time.Now()
	err := waitForRetry(ctx, func(time.Duration) { t.Fatal("a cancellable wait must not block in sleep") }, time.Hour)

	if !errors.Is(err, context.Canceled) {
		t.Fatalf("expected cancellation, got %v", err)
	}

	if time.Since(started) > time.Second {
		t.Fatal("cancelled wait did not return promptly")
	}

	if len(stages) != 1 || stages[0] != LoginStageRetryWait {
		t.Fatalf("unexpected stages %v", stages)
	}
}

func TestWaitForRetryKeepsSleepWithoutContext(t *testing.T) {
	var waited time.Duration
	if err := waitForRetry(nil, func(delay time.Duration) { waited = delay }, 3*time.Second); err != nil {
		t.Fatal(err)
	}

	if waited != 3*time.Second {
		t.Fatalf("expected the injected sleep, waited %s", waited)
	}
}

func TestAuthenticationRequestStopsAfterCancellation(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()

	sut := &appstore{authRetrySleep: func(time.Duration) { t.Fatal("a stopped sign-in must not retry") }}
	if _, err := sut.sendAuthenticationRequest(http.Request{Context: ctx}); !errors.Is(err, context.Canceled) {
		t.Fatalf("expected cancellation, got %v", err)
	}
}

func TestLoginRejectsEndedContextBeforeWork(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), time.Nanosecond)
	defer cancel()
	<-ctx.Done()

	if _, err := (&appstore{}).Login(LoginInput{Context: ctx}); !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("expected deadline error, got %v", err)
	}
}
