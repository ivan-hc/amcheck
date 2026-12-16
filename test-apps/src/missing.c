/* missing: dlopen a library that does not exist, reporting dlerror. */
#include <dlfcn.h>
#include <stdio.h>
int main(void) {
  void *h = dlopen("libnosuchthing.so.9", RTLD_NOW);
  if (!h) { fprintf(stderr, "%s\n", dlerror()); return 1; }
  return 0;
}
