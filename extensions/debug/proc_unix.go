//go:build !windows

package main

import (
	"os/exec"
	"syscall"
)

// procGroup: the command leads a process group, so what it starts ends with it
func procGroup(cmd *exec.Cmd) {
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
}

// procEnd asks the command's group to end (SIGTERM), or kills it
func procEnd(cmd *exec.Cmd, kill bool) {
	sig := syscall.SIGTERM
	if kill {
		sig = syscall.SIGKILL
	}
	syscall.Kill(-cmd.Process.Pid, sig)
}
