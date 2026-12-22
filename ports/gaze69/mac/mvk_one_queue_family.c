// A Vulkan driver (ICD) that forwards everything to MoltenVK and reports only the first of its
// queue families. MoltenVK lists four identical families; ANGLE's Vulkan backend creates its
// device at start-up only when exactly one family can draw, and with more it goes on without a
// device and aborts in its first vkCreateBuffer.
//
// MVK_ONE_QUEUE_FAMILY_DRIVER names libMoltenVK.dylib; without it, the one beside this library.
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef void (*VoidFunction)(void);
typedef VoidFunction (*GetProcAddr)(void* instance, const char* name);
typedef int32_t (*Negotiate)(uint32_t* version);
typedef void (*QueueFamilies)(void* device, uint32_t* count, void* properties);

static void* driver;
static GetProcAddr instance_proc, device_proc;
static Negotiate negotiate;
static QueueFamilies families, families2, families2_khr;

static void load(void) {
    if (driver) return;
    const char* path = getenv("MVK_ONE_QUEUE_FAMILY_DRIVER");
    char beside[1024];
    if (!path) {
        Dl_info self;
        if (dladdr((void*)&load, &self) && self.dli_fname) {
            const char* slash = strrchr(self.dli_fname, '/');
            snprintf(beside, sizeof beside, "%.*s/libMoltenVK.dylib", slash ? (int)(slash - self.dli_fname) : 1, slash ? self.dli_fname : ".");
            path = beside;
        }
    }
    driver = path ? dlopen(path, RTLD_NOW | RTLD_LOCAL) : NULL;
    if (!driver) {
        fprintf(stderr, "mvk_one_queue_family: cannot load %s: %s\n", path ? path : "libMoltenVK.dylib", dlerror());
        abort();
    }
    instance_proc = (GetProcAddr)dlsym(driver, "vk_icdGetInstanceProcAddr");
    device_proc = (GetProcAddr)dlsym(driver, "vk_icdGetPhysicalDeviceProcAddr");
    negotiate = (Negotiate)dlsym(driver, "vk_icdNegotiateLoaderICDInterfaceVersion");
    if (!instance_proc || !negotiate) {
        fprintf(stderr, "mvk_one_queue_family: %s is not a Vulkan driver\n", path);
        abort();
    }
}

// Both forms of the call: a null array asks for the count, otherwise at most *count are written.
static void one(QueueFamilies real, void* device, uint32_t* count, void* properties) {
    if (!properties) {
        real(device, count, NULL);
        if (*count > 1) *count = 1;
        return;
    }
    if (*count > 1) *count = 1;
    real(device, count, properties);
}
static void one_family(void* device, uint32_t* count, void* properties) { one(families, device, count, properties); }
static void one_family2(void* device, uint32_t* count, void* properties) { one(families2, device, count, properties); }
static void one_family2_khr(void* device, uint32_t* count, void* properties) { one(families2_khr, device, count, properties); }

__attribute__((visibility("default"))) int32_t vk_icdNegotiateLoaderICDInterfaceVersion(uint32_t* version) {
    load();
    return negotiate(version);
}

__attribute__((visibility("default"))) VoidFunction vk_icdGetInstanceProcAddr(void* instance, const char* name) {
    load();
    const VoidFunction real = instance_proc(instance, name);
    if (!real || !name) return real;
    if (!strcmp(name, "vkGetPhysicalDeviceQueueFamilyProperties")) { families = (QueueFamilies)real; return (VoidFunction)one_family; }
    if (!strcmp(name, "vkGetPhysicalDeviceQueueFamilyProperties2")) { families2 = (QueueFamilies)real; return (VoidFunction)one_family2; }
    if (!strcmp(name, "vkGetPhysicalDeviceQueueFamilyProperties2KHR")) { families2_khr = (QueueFamilies)real; return (VoidFunction)one_family2_khr; }
    return real;
}

__attribute__((visibility("default"))) VoidFunction vk_icdGetPhysicalDeviceProcAddr(void* instance, const char* name) {
    load();
    return device_proc ? device_proc(instance, name) : NULL;
}
