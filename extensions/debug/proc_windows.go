//go:build windows

package main

import (
	"os/exec"
	"strconv"
)

func procGroup(cmd *exec.Cmd) {}

// procEnd ends the command and what it started (taskkill /T); Windows has no polite signal for a
// console program without a window
func procEnd(cmd *exec.Cmd, kill bool) {
	exec.Command("taskkill", "/T", "/F", "/PID", strconv.Itoa(cmd.Process.Pid)).Run()
}
