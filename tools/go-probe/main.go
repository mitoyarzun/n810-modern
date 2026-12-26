// go-probe finds out if the Go runtime works on an old kernel.
//
//	GOOS=linux GOARCH=arm GOARM=6 CGO_ENABLED=0 go build -ldflags '-s -w'
//
// Each check has a deadline, because the usual failure on a kernel with a
// missing syscall is a hang, not an error. Build it with Go 1.22: later
// versions need eventfd2, which the 2.6.21 backport does not have.
package main

import (
	"crypto/rand"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"os/signal"
	"runtime"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
)

const deadline = 60 * time.Second

func goroutines() error {
	const n = 2000
	ch := make(chan int)
	for i := 0; i < n; i++ {
		go func() { ch <- i }()
	}
	sum := 0
	for i := 0; i < n; i++ {
		sum += <-ch
	}
	if want := n * (n - 1) / 2; sum != want {
		return fmt.Errorf("sum %d, want %d", sum, want)
	}
	return nil
}

// Locked threads force real futex waits between OS threads. Goroutines alone
// could share one thread and never reach the kernel.
func mutexes() error {
	const workers, rounds = 8, 2000
	var mu sync.Mutex
	var wg sync.WaitGroup
	count := 0
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			runtime.LockOSThread()
			defer runtime.UnlockOSThread()
			for j := 0; j < rounds; j++ {
				mu.Lock()
				count++
				if j%100 == 0 {
					runtime.Gosched() // hold the lock across a switch
				}
				mu.Unlock()
			}
		}()
	}
	wg.Wait()
	if count != workers*rounds {
		return fmt.Errorf("count %d, want %d", count, workers*rounds)
	}
	return nil
}

func atomics64() error {
	var v atomic.Int64
	var wg sync.WaitGroup
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for j := 0; j < 5000; j++ {
				v.Add(1 << 20)
			}
		}()
	}
	wg.Wait()
	if v.Load() != 40000<<20 {
		return fmt.Errorf("got %d", v.Load())
	}
	return nil
}

func timers() error {
	for _, d := range []time.Duration{time.Millisecond, 50 * time.Millisecond, 500 * time.Millisecond} {
		start := time.Now()
		<-time.After(d)
		got := time.Since(start)
		if got < d || got > d+5*time.Second {
			return fmt.Errorf("timer %v fired after %v", d, got)
		}
	}
	t := time.NewTicker(10 * time.Millisecond)
	defer t.Stop()
	for i := 0; i < 20; i++ {
		<-t.C
	}
	return nil
}

var sink [][]byte

func garbage() error {
	var before, after runtime.MemStats
	runtime.ReadMemStats(&before)
	for i := 0; i < 100; i++ {
		sink = nil
		for j := 0; j < 256; j++ {
			sink = append(sink, make([]byte, 4096))
		}
	}
	sink = nil
	runtime.GC()
	runtime.ReadMemStats(&after)
	if after.NumGC <= before.NumGC {
		return fmt.Errorf("no collection ran")
	}
	if after.HeapAlloc > 16<<20 {
		return fmt.Errorf("heap still %d KB", after.HeapAlloc>>10)
	}
	return nil
}

// A loop with no function calls can be stopped only by the SIGURG that the
// runtime sends with tgkill.
func preemption() error {
	old := runtime.GOMAXPROCS(1)
	defer runtime.GOMAXPROCS(old)
	var stop atomic.Bool
	go func() {
		for !stop.Load() {
		}
	}()
	time.Sleep(20 * time.Millisecond)
	stop.Store(true)
	return nil
}

func signals() error {
	c := make(chan os.Signal, 1)
	signal.Notify(c, syscall.SIGUSR1)
	defer signal.Stop(c)
	for i := 0; i < 20; i++ {
		if err := syscall.Kill(os.Getpid(), syscall.SIGUSR1); err != nil {
			return err
		}
		<-c
	}
	return nil
}

func segv() (err error) {
	defer func() {
		if recover() == nil {
			err = fmt.Errorf("nil dereference did not panic")
		}
	}()
	var p *int
	*p = 1
	return nil
}

func tcp() error {
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return err
	}
	defer l.Close()
	go func() {
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			go func() { defer c.Close(); io.Copy(c, c) }()
		}
	}()
	const conns, size = 16, 256 << 10
	errs := make(chan error, conns)
	for i := 0; i < conns; i++ {
		go func() {
			errs <- func() error {
				c, err := net.Dial("tcp", l.Addr().String())
				if err != nil {
					return err
				}
				defer c.Close()
				go func() { c.Write(make([]byte, size)) }()
				_, err = io.ReadFull(c, make([]byte, size))
				return err
			}()
		}()
	}
	for i := 0; i < conns; i++ {
		if err := <-errs; err != nil {
			return err
		}
	}
	// A read deadline needs the poller and the timers together.
	c, err := net.Dial("tcp", l.Addr().String())
	if err != nil {
		return err
	}
	defer c.Close()
	c.SetReadDeadline(time.Now().Add(100 * time.Millisecond))
	_, err = c.Read(make([]byte, 1))
	if ne, ok := err.(net.Error); !ok || !ne.Timeout() {
		return fmt.Errorf("read deadline: got %v", err)
	}
	return nil
}

func udp() error {
	a, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		return err
	}
	defer a.Close()
	go a.WriteTo([]byte("ping"), a.LocalAddr())
	b := make([]byte, 16)
	n, _, err := a.ReadFrom(b)
	if err == nil && string(b[:n]) != "ping" {
		err = fmt.Errorf("got %q", b[:n])
	}
	return err
}

func files() error {
	f, err := os.CreateTemp("", "go-probe")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	defer f.Close()
	if _, err := f.WriteString("hello"); err != nil {
		return err
	}
	if err := f.Sync(); err != nil {
		return err
	}
	b, err := os.ReadFile(f.Name())
	if err == nil && string(b) != "hello" {
		err = fmt.Errorf("read back %q", b)
	}
	return err
}

func random() error {
	_, err := rand.Read(make([]byte, 32))
	return err
}

func child() error {
	out, err := exec.Command("/bin/echo", "hi").CombinedOutput()
	if err == nil && string(out) != "hi\n" {
		err = fmt.Errorf("got %q", out)
	}
	return err
}

func main() {
	fmt.Printf("go-probe: %s %s/%s, pid %d\n", runtime.Version(), runtime.GOOS, runtime.GOARCH, os.Getpid())
	checks := []struct {
		name string
		fn   func() error
	}{
		{"goroutines", goroutines}, {"mutexes", mutexes}, {"atomics64", atomics64},
		{"timers", timers}, {"garbage", garbage}, {"preemption", preemption},
		{"signals", signals}, {"segv", segv}, {"tcp", tcp}, {"udp", udp},
		{"files", files}, {"random", random}, {"child", child},
	}
	failed := 0
	for _, c := range checks {
		start := time.Now()
		done := make(chan error, 1)
		go func() { done <- c.fn() }()
		var err error
		select {
		case err = <-done:
		case <-time.After(deadline):
			err = fmt.Errorf("no result after %v", deadline)
		}
		if err != nil {
			failed++
			fmt.Printf("  FAIL  %-11s %v\n", c.name, err)
			continue
		}
		fmt.Printf("  ok    %-11s %v\n", c.name, time.Since(start).Round(time.Millisecond))
	}
	if failed > 0 {
		fmt.Printf("go-probe: %d of %d FAILED\n", failed, len(checks))
		os.Exit(1)
	}
	fmt.Printf("go-probe: all %d passed\n", len(checks))
}
