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
