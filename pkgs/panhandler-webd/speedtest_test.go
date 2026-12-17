package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

func TestReadSpeed(t *testing.T) {
	speedPath = filepath.Join(t.TempDir(), "result.json")
	if r := readSpeed(); r != nil {
		t.Fatalf("missing file: got %+v, want nil", r)
	}
	os.WriteFile(speedPath, []byte(`{"mode":"tor","latencyMs":310,"jitterMs":40,"downMbps":4.2,"upMbps":1.5,"error":""}`), 0o644)
	if r := readSpeed(); r == nil || r.Mode != "tor" || r.Rating != "poor" {
		t.Fatalf("got %+v, want a poor Tor result", r)
	}
	os.WriteFile(speedPath, []byte(`{"mode":"evil","downMbps":-3,"error":"x\u001b[31m"}`), 0o644)
	if r := readSpeed(); r.Mode != "unknown" || r.DownMbps != 0 || r.Error != "x[31m" || r.Rating != "" {
		t.Fatalf("got %+v, want mode unknown, clamped numbers, stripped error, no rating", r)
	}
}

func TestRate(t *testing.T) {
	for _, c := range []struct {
		r    SpeedResult
		want string
	}{
		{SpeedResult{DownMbps: 42, UpMbps: 24, LatencyMs: 37}, "excellent"},
		{SpeedResult{DownMbps: 42, UpMbps: 24, LatencyMs: 90}, "good"},
		{SpeedResult{DownMbps: 6, UpMbps: 2, LatencyMs: 40}, "fair"},
		{SpeedResult{DownMbps: 50, UpMbps: 20, LatencyMs: 400}, "poor"},
		{SpeedResult{DownMbps: 50, UpMbps: 20, LatencyMs: 10, Error: "upload failed"}, ""},
	} {
		if got := rate(c.r); got != c.want {
			t.Errorf("rate(%+v) = %q, want %q", c.r, got, c.want)
		}
	}
}

func TestSpeedTestEndpoints(t *testing.T) {
	speedPath = filepath.Join(t.TempDir(), "result.json")
	w := httptest.NewRecorder()
	routes(&NM{}).ServeHTTP(w, httptest.NewRequest(http.MethodGet, "http://panhandler:8080/api/speedtest", nil))
	var got SpeedTest
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &got) != nil || got.Running || got.Last != nil {
		t.Fatalf("GET: %d %s", w.Code, w.Body)
	}
	r := httptest.NewRequest(http.MethodPost, "http://panhandler:8080/api/speedtest", nil)
	r.Header.Set("Origin", "http://evil.example")
	w = httptest.NewRecorder()
	routes(&NM{}).ServeHTTP(w, r)
	if w.Code != http.StatusForbidden {
		t.Fatalf("cross-origin POST: %d, want 403", w.Code)
	}
}
