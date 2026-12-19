// Connects to a named pipe as soon as it starts and reports whether the server answered.
//
//   windows-fast-client.exe <pipe> [ms to wait before connecting]
#include <stdio.h>
#include <stdlib.h>
#include <windows.h>

int
main(int argc, char **argv) {
  if (argc < 2) return 2;
  if (argc > 2) Sleep(atoi(argv[2]));

  HANDLE pipe = CreateFileA(argv[1], GENERIC_READ | GENERIC_WRITE, 0, NULL, OPEN_EXISTING, 0, NULL);
  if (pipe == INVALID_HANDLE_VALUE) {
    printf("open-failed %lu\n", GetLastError());
    return 2;
  }

  char data[64];
  DWORD read = 0;
  BOOL ok = ReadFile(pipe, data, sizeof(data), &read, NULL);

  if (ok && read > 0) {
    printf("served\n");
    return 0;
  }

  printf("dropped %lu\n", ok ? 0 : GetLastError());
  return 1;
}
