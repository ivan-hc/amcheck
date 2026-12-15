/* vk: dlopen libvulkan and call vkCreateInstance, then sleep for sampling. */
#include <dlfcn.h>
#include <stdio.h>
#include <unistd.h>
typedef int VkResult;
typedef struct {
  int sType; const void *pNext; unsigned flags; const void *pAppInfo;
  unsigned enabledLayerCount; const char *const *ppLayers;
  unsigned enabledExtensionCount; const char *const *ppExts;
} VkInfo;
typedef VkResult (*create_fn)(const VkInfo *, const void *, void **);
int main(void) {
  void *h = dlopen("libvulkan.so.1", RTLD_NOW);
  if (!h) { fprintf(stderr, "%s\n", dlerror()); return 1; }
  create_fn f = (create_fn)dlsym(h, "vkCreateInstance");
  if (!f) return 2;
  VkInfo info = {1, 0, 0, 0, 0, 0, 0, 0};   /* VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO */
  void *inst = 0;
  VkResult r = f(&info, 0, &inst);
  fprintf(stderr, "vkCreateInstance %d\n", r);
  sleep(60);
  return 0;
}
