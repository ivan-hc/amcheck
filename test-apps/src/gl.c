/* gl: dlopen libGL, then sleep so the probe can sample it. */
#include <dlfcn.h>
#include <stdio.h>
#include <unistd.h>
int main(void) {
  void *h = dlopen("libGL.so.1", RTLD_NOW);
  if (!h) { fprintf(stderr, "%s\n", dlerror()); return 1; }
  sleep(60);
  return 0;
}
