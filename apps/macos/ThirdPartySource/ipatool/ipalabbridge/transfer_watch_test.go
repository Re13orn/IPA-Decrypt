package main

import (
	"context"
	"errors"
	"testing"
	"time"
)

func TestTransferCancellationStopsContext(t *testing.T) {
	resetTransferCancellation()
	ctx, end := beginTransferCancellation()
	defer end()

	requestTransferCancellation()

	select {
	case <-ctx.Done():
		if !errors.Is(ctx.Err(), context.Canceled) {
			t.Fatalf("expected cancellation, got %v", ctx.Err())
		}
	case <-time.After(time.Second):
		t.Fatal("transfer context did not stop after cancellation")
	}
}

func TestTransferCancellationResetKeepsContextActive(t *testing.T) {
	requestTransferCancellation()
	resetTransferCancellation()
	ctx, end := beginTransferCancellation()
	defer end()

	select {
	case <-ctx.Done():
		t.Fatalf("reset context stopped early: %v", ctx.Err())
	case <-time.After(500 * time.Millisecond):
	}
}
