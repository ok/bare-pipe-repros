# bare-pipe repros

Minimal reproductions for two gaps in [bare-pipe](https://github.com/holepunchto/bare-pipe) that
matter to any per-user local server (a daemon and its CLI, say), runnable against any build so the
same script shows the gap on the current release and its absence on the proposed change.

| # | Gap | Where it shows |
|---|---|---|
| 1 | A server cannot learn which user or process connected, and a client cannot learn who runs the server. bare-pipe exposes no peer credentials and no file descriptor. | every platform |
| 2 | A server cannot restrict its pipe to the current user. On Unix the socket mode is `0777 & ~umask`; on Windows libuv creates the pipe with the default DACL, which grants Everyone read, and never sets `PIPE_REJECT_REMOTE_CLIENTS`. | Unix under a permissive umask; Windows always, for any program that opens the pipe read-only |

The proposed change adds `pipe.remoteCredentials()` and a `listen({ ownerOnly: true })` option
(branch `remote-credentials-owner-only`).

## What the scripts do

`repro/server.js` listens on a socket or pipe and writes a line of private data to whoever
connects, the way a daemon answers its client. It logs the peer's credentials if the build can
report them. `repro/client.js` connects, logs who runs the server, and prints what it received.
Both take the bare-pipe build to load as an argument, so the same scripts run against the npm
release and a local checkout.

| Script | Runs on | What it shows |
|---|---|---|
| `repro/linux.sh` | `node:22` in Docker, two local users (alice runs the server, bob is another account) | who gets in under umask `022` and `000`; whether the server can tell bob from alice; the upstream test suite on the fix |
| `repro/macos.sh` | a macOS host, one user | peer credentials on both ends; the socket mode under umask `000` with and without `ownerOnly` |
| `repro/windows.ps1` | a Windows machine with two local accounts | whether another account gets in with a bare-pipe client and with a plain read-only open (`cmd`'s `type`); the SID the server sees; six attempts, to cover instances created after the first |
| `repro/windows-diag.ps1` | the same machine | which ways of starting a process as the second account work there (a setup aid, not evidence) |

## Run

```bash
git clone https://github.com/holepunchto/bare-pipe ../bare-pipe   # or a checkout of the fix branch
./run-evidence.sh                      # Linux arm64 + amd64 in Docker → evidence/linux-*.txt
./repro/macos.sh | tee evidence/macos-$(uname -m).txt
```

On Windows (as the owner account, with the fix branch at `C:\repro\bare-pipe`):

```powershell
powershell -ExecutionPolicy Bypass -File C:\repro\bare-pipe-repros\repro\windows.ps1
```

## Results

Release is `bare-pipe@4.3.1` from npm. Upstream `main` (`72c8b37`) differs from 4.3.1 only in
`.github/`; the Linux run builds and runs it anyway. Fix is the `remote-credentials-owner-only`
branch built from source.

**Linux** (`evidence/linux-arm64.txt`, `evidence/linux-amd64.txt`; Bare 1.33.4):

| Build | umask | Server mode | Socket | bob (another user) | Server's view of the peer |
|---|---|---|---|---|---|
| release | 022 | plain | `srwxr-xr-x` | `EACCES` | unknown |
| release | 000 | plain | `srwxrwxrwx` | **connects, reads the private data** | unknown |
| release | 000 | `ownerOnly` asked for | `srwxrwxrwx` (option ignored) | **connects, reads the private data** | unknown |
| main | 000 | plain | `srwxrwxrwx` | **connects, reads the private data** | unknown |
| fix | 000 | plain | `srwxrwxrwx` | connects | `uid 1002` (bob), so the server can refuse him |
| fix | 000 | `ownerOnly` | `srw-------` | `EACCES` | — |
| fix | 022 | `ownerOnly` | `srw-------` | `EACCES` | — |

The upstream test suite passes on the fix branch on both architectures (97/97).

**macOS** (`evidence/macos-arm64.txt`; macOS 15.7.9, Bare 1.33.4): on the release neither end can
learn anything about the other; on the fix both ends report `{ pid, uid, gid }`, and `ownerOnly`
makes the socket `srw-------` under umask `000`, where the release leaves it `srwxrwxrwx`.

**Windows** (`evidence/windows-AMD64.txt`; Windows 11 Pro build 26200, Bare 1.33.4; userB is a
second local standard account):

| Build | Server mode | userB, bare-pipe client | userB, read-only open (`type`) | Server's view of the peer |
|---|---|---|---|---|
| release | plain | `EPERM` | **reads the private data** | unknown |
| release | `ownerOnly` asked for (ignored) | `EPERM` | **reads the private data** | unknown |
| fix | plain | `EPERM` | reads the private data | userB's SID (`…-1002`), so the server can refuse it |
| fix | `ownerOnly` | `EPERM` ×6 | `Access is denied.` | — |

A bare-pipe client of another user is refused even on the release: when the read-write open is
denied, libuv retries with `GENERIC_READ | FILE_WRITE_ATTRIBUTES`, and the default DACL gives
Everyone plain read only. Any program that asks for read access alone, `cmd`'s `type` here, gets
in and receives what the server writes. The owner connects in every row, and with the fix both ends
report the owner's SID (`…-1001`). An earlier run without the read-only open is kept as
`evidence/windows-AMD64-run1.txt`.

## An owner-only server drops a client that connects as soon as it starts (Windows)

Separate from the two gaps above, and found in `bare-pipe@4.4.2`, which has `ownerOnly`. On
Windows an owner-only server checks each accepted client and drops, without an error, a client whose
process was created after the pipe connected, as a process that reused the ID of a peer that exited.
It takes the time the pipe connected from the coarse system clock (`GetSystemTimeAsFileTime`), while
process creation times come from the precise clock. The coarse clock trails the precise one by up to
a tick, so a client of the same user that connects within a tick of starting can look newer than its
own connection, and is dropped. The client sees the pipe close before any data arrives.

Programs that start slowly never meet it: a Bare or Node client takes far longer than a tick to
reach its first connection. A small native client does.

`repro/windows-fast-client.c` connects to a pipe as its first action and reports whether the server
answered. `repro/windows-fast-client-server.js` is an owner-only server that writes a line to
whoever it accepts. `repro/windows-fast-client.ps1` builds the client and counts the outcome against
the release, against the release with a client that waits 100 ms first, and against a build of the
fix. `repro/windows-fast-client-trace.patch` makes bare-pipe 4.4.2 print the times it compares.

The fix (branch `owner-check-precise-clock`) takes the time the pipe connected from
`GetSystemTimePreciseAsFileTime`.

From a developer PowerShell (for `cl`), with a build of the fix branch and, optionally, of 4.4.2
with the trace patch applied:

```powershell
powershell -ExecutionPolicy Bypass -File repro\windows-fast-client.ps1 -Fix C:\repro\bare-pipe-fix -Trace C:\repro\bare-pipe-trace
```

**Result** (`evidence/windows-fast-client-AMD64.txt`; Windows 11 Pro build 26200, Bare 1.40.2;
server and client are the same user in the same session):

| Build | Client | Served | Dropped |
|---|---|---|---|
| release 4.4.2 | connects at once | 151 | **49 of 200** |
| release 4.4.2 | waits 100 ms first | 40 | 0 of 40 |
| fix | connects at once | 200 | 0 of 200 |

In the traced run, each of the 3 drops in 20 connections shows a process creation time about 1.2 ms
later than the coarse time the pipe connected and about 6 ms earlier than the precise clock read at
the same point:

```
acl pid=15036 created=134421802574997697 connected=134421802574985609 precise=134421802575062348 drop=1
acl pid=7236 created=134421802575629453 connected=134421802575664458 precise=134421802575670930 drop=0
```

The upstream test suite passes on the fix build on Windows.
