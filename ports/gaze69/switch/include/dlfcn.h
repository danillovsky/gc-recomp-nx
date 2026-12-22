// Minimal <dlfcn.h> for the Switch build: the executable is static, so there are no
// libraries to open. dlsym(RTLD_DEFAULT, name) finds the runtime's hle_ and wrap_
// replacements that translated code imports (nx_posix.cpp holds the table).
#pragma once
#ifdef __cplusplus
extern "C" {
#endif
#define RTLD_LAZY 1
#define RTLD_NOW 2
#define RTLD_NOLOAD 4
#define RTLD_DEFAULT ((void*)0)
typedef struct { const char* dli_fname; void* dli_fbase; const char* dli_sname; void* dli_saddr; } Dl_info;
void* dlopen(const char* file, int mode);
void* dlsym(void* handle, const char* name);
int dlclose(void* handle);
int dladdr(const void* address, Dl_info* info);
#ifdef __cplusplus
}
#endif
