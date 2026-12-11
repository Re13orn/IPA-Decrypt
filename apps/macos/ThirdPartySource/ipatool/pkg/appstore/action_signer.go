package appstore

import (
	"context"
	"fmt"

	"github.com/majd/ipatool/v2/internal/sap"
	"github.com/majd/ipatool/v2/pkg/http"
)

type SAPConfig struct {
	AuthEndpoint   string
	SetupURL       string
	CertificateURL string
	Version        uint32
}

type ActionSigner interface {
	http.ActionSigner
	Close() error
}

type ActionSignerFactory func(config SAPConfig, machineID []byte) (ActionSigner, error)

func frameworkActionSignerFactory(client http.Executor) ActionSignerFactory {
	create := frameworkContextSignerFactory(client)

	return func(config SAPConfig, machineID []byte) (ActionSigner, error) {
		return create(context.Background(), config, machineID)
	}
}

// frameworkContextSignerFactory creates SAP signers whose setup stops when ctx ends
func frameworkContextSignerFactory(client http.Executor) func(context.Context, SAPConfig, []byte) (ActionSigner, error) {
	return func(ctx context.Context, config SAPConfig, machineID []byte) (ActionSigner, error) {
		signer, err := sap.NewSigner(ctx, sap.Config{SetupURL: config.SetupURL, CertificateURL: config.CertificateURL, Version: config.Version, HardwareID: machineID, HTTPClient: client})
		if err != nil {
			return nil, fmt.Errorf("create SAP signer: %w", err)
		}

		return signer, nil
	}
}
