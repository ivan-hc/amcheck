/* glerr: print a GL init error and exit 3, as a failing GL app does. */
#include <stdio.h>
int main(void){ fprintf(stderr,"glXCreateContext failed: no framebuffer config\n"); return 3; }
