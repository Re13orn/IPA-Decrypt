package main

import (
	"errors"
	"fmt"
	"strings"
	"testing"

	"github.com/majd/ipatool/v2/pkg/appstore"
)

func TestLoginDiagnostics(t *testing.T) {
	cases := []struct {
		input              error
		reason, diagnostic string
	}{
		{fmt.Errorf("login: %w", appstore.ErrAuthCodeRequired), "code", "login/2fa-required"},
		{errors.New("authentication request failed (HTTP 404, 204, 404) private-account@example.invalid"), "endpoint", "login/request HTTP 404, 204, 404"},
		{errors.New("get Store authentication bag: unsupported authentication endpoint private@example.invalid"), "endpoint", "login/bag-auth-endpoint"},
		{errors.New("get Store authentication bag: prepare Store framework: load Store runtime private@example.invalid"), "endpoint", "login/store-runtime"},
		{errors.New("get Store authentication bag: unsupported SAP version 199"), "endpoint", "login/bag-sap-version"},
		{errors.New("prepare Apple authentication: anisette exchange failed"), "provisioning", "login/provisioning"},
		{errors.New("apple did not complete verification; try a fresh 2FA code"), "verification", "login/verification"},
		{appstore.NewErrorWithMetadata(errors.New("bad credentials"), struct{ Data struct{ FailureType string } }{struct{ FailureType string }{"-5000"}}), "credentials", "login/request Apple -5000"},
	}
	for _, test := range cases {
		reason, detail := classify("login", test.input)
		if reason != test.reason || detail != test.diagnostic || strings.Contains(detail, "@") {
			t.Fatalf("got %q %q; expected %q %q", reason, detail, test.reason, test.diagnostic)
		}
	}
}

func TestAcquireResponseDiagnostics(t *testing.T) {
	withFailureType := func(code string, dialog bool) error {
		var metadata struct {
			Data struct {
				FailureType string
				Dialog      []string
			}
		}
		metadata.Data.FailureType = code
		if dialog {
			metadata.Data.Dialog = []string{"private@example.invalid"}
		}
		return appstore.NewErrorWithMetadata(
			errors.New("Apple returned private@example.invalid token=SECRET"), metadata)
	}
	cases := []struct {
		name               string
		input              error
		reason, diagnostic string
	}{
		{"numeric failure type", withFailureType("9610", false), "request", "acquire/request Apple 9610"},
		{"wrapped failure type", fmt.Errorf("failed to purchase item: %w", withFailureType("-5000", false)), "request", "acquire/request Apple -5000"},
		{"http status", errors.New("acquire failed: HTTP 503 private@example.invalid token=SECRET"), "request", "acquire/request HTTP 503"},
		{"joined fallback keeps original code", fmt.Errorf("retry failed: %w", errors.Join(
			errors.New("subscription required"),
			appstore.NewErrorWithMetadata(appstore.ErrTemporarilyUnavailable, struct {
				Data struct{ FailureType string }
			}{struct{ FailureType string }{"2059"}}))), "request", "acquire/request Apple 2059"},
		{"raw error is excluded", errors.New("private@example.invalid token=SECRET"), "request", "acquire/request"},
	}
	for _, test := range cases {
		reason, detail := classify("acquire", test.input)
		if reason != test.reason || detail != test.diagnostic {
			t.Fatalf("%s: got %q %q; expected %q %q", test.name, reason, detail, test.reason, test.diagnostic)
		}
		for _, forbidden := range []string{"example.invalid", "SECRET", "private"} {
			if strings.Contains(detail, forbidden) {
				t.Fatalf("%s: diagnostic leaked raw error text: %q", test.name, detail)
			}
		}
	}
}
