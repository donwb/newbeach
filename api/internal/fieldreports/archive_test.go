package fieldreports

import (
	"crypto/sha256"
	"fmt"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestPrivateArchive(t *testing.T) {
	dir := t.TempDir()
	a := &Archive{Root: dir, Key: testKey}
	url := "/field-archive/" + testID
	require.Equal(t, 401, call(a, "GET", url, "no", "").Code)
	require.Equal(t, 404, call(a, "PUT", "/field-archive/other", testKey, "").Code)
	put := func(start int, content string) int {
		r := httptest.NewRequest("PUT", url, strings.NewReader(content))
		r.Header.Set("Authorization", "Bearer "+testKey)
		r.Header.Set("Upload-Offset", fmt.Sprint(start))
		r.Header.Set("Upload-Length", "6")
		r.Header.Set("Upload-SHA256", fmt.Sprintf("%x", sha256.Sum256([]byte("abcdef"))))
		w := httptest.NewRecorder()
		a.ServeHTTP(w, r)
		return w.Code
	}
	require.Equal(t, 422, put(0, "123456"))
	require.Equal(t, 200, put(0, "abc"))
	require.Equal(t, 409, put(0, "abc"))
	a = &Archive{Root: dir, Key: testKey}
	require.JSONEq(t, `{"offset":3}`, call(a, "GET", url, testKey, "").Body.String())
	require.Equal(t, 200, put(3, "def"))
	// Simulate the receiver dying after the last write but before rename.
	base := filepath.Join(dir, testID)
	require.NoError(t, os.Rename(base+".mov", base+".part"))
	require.Equal(t, 200, put(6, ""))
	require.Contains(t, call(a, "GET", url, testKey, "").Body.String(), fmt.Sprintf("%x", sha256.Sum256([]byte("abcdef"))))
	data, err := os.ReadFile(filepath.Join(dir, testID+".mov"))
	require.NoError(t, err)
	require.Equal(t, "abcdef", string(data))
	require.Equal(t, 204, call(a, "DELETE", url, testKey, "").Code)
	require.NoFileExists(t, filepath.Join(dir, testID+".mov"))
	require.Equal(t, 410, put(0, "abc"))
	url = "/field-archive/12345678-1234-1234-1234-123456789abc"
	require.Equal(t, 200, put(0, "abc"))
	require.Equal(t, 204, call(a, "DELETE", url, testKey, "").Code)
	require.Equal(t, 410, put(3, "def"))
	a.Root = filepath.Join(dir, "missing-volume")
	require.Equal(t, 503, put(0, "abc"))
	require.NoDirExists(t, a.Root)
}
