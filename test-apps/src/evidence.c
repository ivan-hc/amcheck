/* evidence-app: link libz and name GL libraries in strings for evidence.sh. */
#include <zlib.h>
#include <stdio.h>
static const char *names[] = { "renderer_opengl2.so", "libGL.so.1" };
int main(int argc, char **argv) { (void)argv; printf("%d %s\n", (int)compressBound(10), names[argc % 2]); return 0; }
