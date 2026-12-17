package fieldreports

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
)

// Archive runs on the Studio behind a private HTTPS reverse proxy. root
// must already exist so a missing archive volume never fills the boot disk.
// Serialize writes, including deletes. There is no video download endpoint.
type Archive struct {
	Root, Key string
	mu        sync.Mutex
}

const chunkLimit = 2 << 20
const movieLimit = 256 << 20

type progress struct {
	Offset   int64  `json:"offset"`
	Checksum string `json:"checksum,omitempty"`
}

func (a *Archive) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	if !authorized(r, a.Key) {
		w.WriteHeader(401)
		return
	}
	id, ok := strings.CutPrefix(r.URL.Path, "/field-archive/")
	if !ok || !validID.MatchString(id) {
		w.WriteHeader(404)
		return
	}
	if r.Method != "PUT" && r.Method != "GET" && r.Method != "DELETE" {
		w.WriteHeader(405)
		return
	}
	var data []byte
	if r.Method == "PUT" {
		var err error
		data, err = io.ReadAll(http.MaxBytesReader(w, r.Body, chunkLimit))
		if err != nil {
			w.WriteHeader(400)
			return
		}
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	info, err := os.Stat(a.Root)
	if err != nil || !info.IsDir() {
		w.WriteHeader(503)
		return
	}
	base := filepath.Join(a.Root, strings.ToLower(id))
	if r.Method == "DELETE" {
		if err := os.WriteFile(base+".deleted", nil, 0600); err != nil {
			w.WriteHeader(503)
			return
		}
		for _, suffix := range []string{".mov", ".part"} {
			if err := os.Remove(base + suffix); err != nil && !os.IsNotExist(err) {
				w.WriteHeader(503)
				return
			}
		}
		w.WriteHeader(204)
		return
	}
	if _, err := os.Stat(base + ".deleted"); !os.IsNotExist(err) {
		w.WriteHeader(410)
		return
	}
	state, err := readProgress(base)
	if err != nil {
		w.WriteHeader(503)
		return
	}
	if r.Method == "PUT" {
		offset, err1 := strconv.ParseInt(r.Header.Get("Upload-Offset"), 10, 64)
		length, err2 := strconv.ParseInt(r.Header.Get("Upload-Length"), 10, 64)
		digest := r.Header.Get("Upload-SHA256")
		decoded, err3 := hex.DecodeString(digest)
		if err1 != nil || err2 != nil || err3 != nil || len(decoded) != sha256.Size || length > movieLimit ||
			length <= 0 || offset < 0 || offset > length || length-offset < int64(len(data)) ||
			(len(data) == 0 && offset != length) {
			w.WriteHeader(400)
			return
		}
		if state.Checksum != "" || offset != state.Offset {
			w.WriteHeader(409)
			return
		}
		if err := appendChunk(base+".part", data); err != nil {
			w.WriteHeader(503)
			return
		}
		state.Offset += int64(len(data))
		if state.Offset == length {
			state.Checksum, err = fileDigest(base + ".part")
			if err != nil {
				w.WriteHeader(503)
				return
			}
			if state.Checksum != digest {
				if err := os.Remove(base + ".part"); err != nil {
					w.WriteHeader(503)
					return
				}
				w.WriteHeader(422)
				return
			}
			if err := os.Rename(base+".part", base+".mov"); err != nil {
				w.WriteHeader(503)
				return
			}
		}
	}
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(state)
}

func appendChunk(name string, data []byte) error {
	f, err := os.OpenFile(name, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0600)
	if err != nil {
		return err
	}
	_, err = f.Write(data)
	if err == nil {
		err = f.Sync()
	}
	return errors.Join(err, f.Close())
}

func readProgress(base string) (progress, error) {
	if info, err := os.Stat(base + ".mov"); err == nil {
		digest, err := fileDigest(base + ".mov")
		return progress{info.Size(), digest}, err
	} else if !os.IsNotExist(err) {
		return progress{}, err
	}
	info, err := os.Stat(base + ".part")
	if os.IsNotExist(err) {
		return progress{}, nil
	}
	if err != nil {
		return progress{}, err
	}
	return progress{Offset: info.Size()}, nil
}

func fileDigest(name string) (string, error) {
	f, err := os.Open(name)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	_, err = io.Copy(h, f)
	return hex.EncodeToString(h.Sum(nil)), err
}
