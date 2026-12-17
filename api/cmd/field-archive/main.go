// The optional single-owner media receiver. No cloud or camera dependencies.
package main

import (
	"log"
	"net/http"
	"os"
	"path/filepath"
	"time"

	"github.com/donwb/beach/api/internal/fieldreports"
)

func main() {
	root, key := os.Getenv("FIELD_ARCHIVE_ROOT"), os.Getenv("FIELD_ARCHIVE_KEY")
	if !filepath.IsAbs(root) || len(key) < 32 {
		log.Fatal("set FIELD_ARCHIVE_ROOT and a dedicated FIELD_ARCHIVE_KEY (32+ characters)")
	}
	port := os.Getenv("FIELD_ARCHIVE_PORT")
	if port == "" {
		port = "8738"
	}
	server := http.Server{Addr: "127.0.0.1:" + port, Handler: &fieldreports.Archive{Root: root, Key: key}, ReadTimeout: 30 * time.Second,
		WriteTimeout: 45 * time.Second, IdleTimeout: time.Minute, MaxHeaderBytes: 16384}
	log.Fatal(server.ListenAndServe())
}
