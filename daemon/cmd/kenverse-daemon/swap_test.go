package main

import "testing"

// Pemetaan MemorySwap Docker: 0 = tanpa swap, -1 = swap tanpa batas, RAM 0 = tanpa batas.
func TestSwapLimit(t *testing.T) {
	const mb = 1024 * 1024
	cases := []struct{ mem, swap, want int64 }{
		{1024, 0, 1024 * mb},   // RAM terbatas, tanpa swap
		{1024, 512, 1536 * mb}, // RAM + swap
		{1024, -1, -1},         // swap tanpa batas
		{0, 0, 0},              // RAM tanpa batas, tanpa swap
		{0, -1, -1},            // RAM dan swap tanpa batas
		{0, 512, 0},            // swap terbatas diabaikan bila RAM tanpa batas
	}
	for _, c := range cases {
		if got := swapLimit(c.mem, c.swap); got != c.want {
			t.Errorf("swapLimit(%d, %d) = %d, want %d", c.mem, c.swap, got, c.want)
		}
	}
}
