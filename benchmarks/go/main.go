package main

import (
	"encoding/json"
	"net/http"
	"os"
	"runtime"
	"strconv"
	"time"
)

func main() {
	workers, _ := strconv.Atoi(os.Getenv("HTTP_WORKERS"))
	if workers > 0 {
		runtime.GOMAXPROCS(workers)
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/up", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.Write([]byte(`{"status":"ok"}`))
	})
	mux.HandleFunc("/json", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]any{"message": "Hello, world!", "items": []int{1, 2, 3}})
	})
	mux.HandleFunc("/cpu", func(w http.ResponseWriter, r *http.Request) {
		count := 0
		for value := 2; value <= 20000; value++ {
			prime := true
			for divisor := 2; divisor*divisor <= value; divisor++ {
				if value%divisor == 0 {
					prime = false
					break
				}
			}
			if prime {
				count++
			}
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]int{"primes": count})
	})
	port := os.Getenv("PORT")
	if port == "" {
		port = "18090"
	}
	server := &http.Server{Addr: "127.0.0.1:" + port, Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	if err := server.ListenAndServe(); err != nil {
		panic(err)
	}
}
