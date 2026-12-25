package model

import (
	"path/filepath"
	"testing"

	"github.com/shopspring/decimal"
)

func TestStartBuildOrderIgnoresExternalAddress(t *testing.T) {
	dbPath := filepath.Join(t.TempDir(), "test.db")
	if err := Init(dbPath, ""); err != nil {
		t.Fatalf("Init sqlite failed: %v", err)
	}
	t.Cleanup(Close)

	builtinAddr := "0x1111111111111111111111111111111111111111"
	attackerAddr := "0x9999999999999999999999999999999999999999"

	w, err := NewWallet(builtinAddr, UsdtBep20)
	if err != nil {
		t.Fatalf("NewWallet failed: %v", err)
	}
	w.Status = WaStatusEnable
	if err := Db.Create(&w).Error; err != nil {
		t.Fatalf("Create builtin wallet failed: %v", err)
	}

	if err := Db.Create(&Rate{
		Crypto:  string(USDT),
		Fiat:    string(CNY),
		Rate:    "7.2",
		RawRate: 7.2,
		Syntax:  "",
	}).Error; err != nil {
		t.Fatalf("Create rate failed: %v", err)
	}

	order, err := StartBuildOrder(OrderParams{
		Money:       decimal.NewFromInt(10),
		ApiType:     OrderApiTypeEpusdt,
		Address:     attackerAddr,
		OrderId:     "ORD-IGNORE-EXT-ADDR-001",
		TradeType:   UsdtBep20,
		RedirectUrl: "https://example.com/return",
		NotifyUrl:   "https://example.com/notify",
		Name:        "test",
		Fiat:        CNY,
	})
	if err != nil {
		t.Fatalf("StartBuildOrder failed: %v", err)
	}

	if order.Address != builtinAddr {
		t.Fatalf("expected builtin address %s, got %s", builtinAddr, order.Address)
	}
}
