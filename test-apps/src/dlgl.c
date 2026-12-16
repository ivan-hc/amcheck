/* dlgl: dlopen libGL and return at once (requires test: a GL library missing from the image). */
#include <dlfcn.h>
#include <stdio.h>
int main(void) {
  void *h = dlopen("libGL.so.1", RTLD_NOW);
  if (!h) { fprintf(stderr, "%s\n", dlerror()); return 1; }
  return 0;
}
