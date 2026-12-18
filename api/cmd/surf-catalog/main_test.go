package main

import (
	"testing"

	"github.com/stretchr/testify/require"
)

func TestCatalog(t *testing.T) {
	lines := catalog()
	require.Equal(t, call{"clean_small", "waist-high"}, lines["Waist-high. Two turns if you're quick."])
	counts := make(map[string]int)
	for text, entry := range lines {
		require.NotEmpty(t, text)
		require.NotContains(t, text, "{")
		counts[entry.Quality]++
		if entry.Quality == "blown" || entry.Quality == "flat" {
			require.Empty(t, entry.Height)
		} else {
			require.NotEmpty(t, entry.Height)
		}
	}
	require.Equal(t, map[string]int{"flat": 5, "blown": 5, "choppy": 25, "clean_small": 10, "good": 15, "firing": 10}, counts)
}
