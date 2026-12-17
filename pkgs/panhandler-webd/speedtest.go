package main

import (
	"encoding/json"
	"math"
	"os"
	"strings"

	"github.com/godbus/dbus/v5"
)

const speedUnit = "ph-speedtest.service"

// speedPath is the speed test's last result (modules/speedtest.nix); a var so tests can point it elsewhere.
var speedPath = "/run/ph-speedtest/result.json"

type SpeedResult struct {
	FinishedAt string  `json:"finishedAt"`
	Mode       string  `json:"mode"` // egress mode the test ran through: direct | tor | unknown
	LatencyMs  float64 `json:"latencyMs"`
	JitterMs   float64 `json:"jitterMs"`
	DownMbps   float64 `json:"downMbps"`
	UpMbps     float64 `json:"upMbps"`
	Error      string  `json:"error"`
	Rating     string  `json:"rating"` // excellent | good | fair | poor; "" when the test failed
}

type SpeedTest struct {
	Running bool         `json:"running"`
	Last    *SpeedResult `json:"last"`
}

func readSpeed() *SpeedResult {
	var r SpeedResult
	b, err := os.ReadFile(speedPath)
	if err != nil || json.Unmarshal(b, &r) != nil {
		return nil
	}
	if r.Mode != "direct" && r.Mode != "tor" {
		r.Mode = "unknown"
	}
	for _, v := range []*float64{&r.LatencyMs, &r.JitterMs, &r.DownMbps, &r.UpMbps} {
		if math.IsNaN(*v) || *v < 0 || *v > 1e6 {
			*v = 0
		}
	}
	if len(r.Error) > 200 {
		r.Error = r.Error[:200]
	}
	r.Error = strings.Map(func(c rune) rune {
		if c < 0x20 || c == 0x7f {
			return -1
		}
		return c
	}, r.Error)
	r.Rating = rate(r)
	return &r
}

// rate grades the uplink by what it carries; thresholds approximate common video-call and streaming needs.
func rate(r SpeedResult) string {
	switch {
	case r.Error != "":
		return ""
	case r.DownMbps >= 25 && r.UpMbps >= 5 && r.LatencyMs <= 60:
		return "excellent"
	case r.DownMbps >= 10 && r.UpMbps >= 2 && r.LatencyMs <= 120:
		return "good"
	case r.DownMbps >= 3 && r.UpMbps >= 1 && r.LatencyMs <= 250:
		return "fair"
	}
	return "poor"
}

func (n *NM) SpeedTest() SpeedTest {
	return SpeedTest{Running: n.unitRunning(speedUnit), Last: readSpeed()}
}

func (n *NM) unitRunning(name string) bool {
	if n == nil || n.conn == nil {
		return false
	}
	var unit dbus.ObjectPath
	if n.conn.Object(sdDest, sdPath).Call(sdDest+".Manager.LoadUnit", 0, name).Store(&unit) != nil {
		return false
	}
	st, err := n.conn.Object(sdDest, unit).GetProperty(sdDest + ".Unit.ActiveState")
	s, _ := st.Value().(string)
	return err == nil && s == "activating"
}

// StartSpeedTest queues the unit (polkit allows webd exactly this); a run in progress is joined, not restarted.
func (n *NM) StartSpeedTest() error {
	var job dbus.ObjectPath
	return n.conn.Object(sdDest, sdPath).Call(sdDest+".Manager.StartUnit", 0, speedUnit, "fail").Store(&job)
}
