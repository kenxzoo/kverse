package main

import "testing"

// CpuQuota: 100 persen = 1 core (quota 100000 dari periode 100000). 987 persen harus diterima walau host hanya 2 core.
func TestCPUQuota(t *testing.T) {
	cases := []struct{ percent, want int64 }{
		{100, 100000},
		{987, 987000},
		{5, 5000},
		{0, 0},
	}
	for _, c := range cases {
		if got := cpuQuota(c.percent); got != c.want {
			t.Errorf("cpuQuota(%d) = %d, want %d", c.percent, got, c.want)
		}
	}
}
