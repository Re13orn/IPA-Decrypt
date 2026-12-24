package main

import (
	"errors"
	"fmt"
	"strings"
	"testing"

	"github.com/majd/ipatool/v2/pkg/appstore"
)

func TestSAPFailureStages(t *testing.T) {
	cases := []struct{ source, stage string }{
		{"failed to initialize SAP action signer: load Apple SAP assets: unavailable", "sap-assets"},
		{"create SAP signer: start Apple SAP runtime: failed", "sap-runtime"},
		{"initialize Apple SAP session: failed", "sap-initialize"},
		{"fetch SAP certificate: connection failed", "sap-certificate"},
		{"Apple plist is missing sign-sap-setup-cert", "sap-certificate"},
		{"create SAP setup message: failed", "sap-exchange"},
		{"complete SAP setup: failed", "sap-setup"},
		{"sign Apple request: failed", "sap-sign"},
		{"create SAP signer: unknown failure", "sap"},
	}
	for _, c := range cases {
		reason, code := classify("login", errors.New(c.source+" email=private@example.com token=SECRET"))
		if reason != "sap" || code != "login/"+c.stage {
			t.Fatalf("stage %s: %s %s", c.stage, reason, code)
		}
		if strings.Contains(code, "SECRET") || strings.Contains(code, "private") {
			t.Fatal("raw error leaked")
		}
	}
	reason, code := classify("login", errors.New("fetch SAP certificate: HTTP 503 token=SECRET"))
	if reason != "sap" || code != "login/sap-certificate HTTP 503" {
		t.Fatalf("numeric status: %s %s", reason, code)
	}
}

func TestBundledAssetFailureStages(t *testing.T) {
	for _, kind := range []string{"path", "configuration", "missing", "permission", "integrity", "read"} {
		reason, code := classify("login", errors.New("load anisette assets: bundled Apple assets "+kind+": private/path token=SECRET"))
		if reason != "bundled-assets" || code != "login/assets-bundle-"+kind {
			t.Fatalf("unexpected redacted result: %s %s", reason, code)
		}
	}
}

func TestIOSAcquireDiagnostics(t *testing.T) {
	withFailureType := func(code string) error {
		return appstore.NewErrorWithMetadata(
			errors.New("Apple returned private@example.invalid token=SECRET"),
			struct{ Data struct{ FailureType string } }{struct{ FailureType string }{code}})
	}
	cases := []struct {
		name               string
		input              error
		reason, diagnostic string
	}{
		{"numeric failure type", withFailureType("9610"), "request", "acquire/request Apple 9610"},
		{"wrapped failure type", fmt.Errorf("failed to purchase item: %w", withFailureType("2059")), "request", "acquire/request Apple 2059"},
		{"http status", errors.New("acquire failed: HTTP 503 private@example.invalid token=SECRET"), "request", "acquire/request HTTP 503"},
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
