// Minimal <sys/mman.h> for the Switch build (Horizon has no POSIX mmap). Anonymous private
// mappings become zeroed, page-aligned heap blocks and protection changes are accepted
// without effect: the runtime uses them for fiber stacks, its function table and the
// texture write tracking, which the Switch build leaves off. Guest memory and translated
// code are mapped with Horizon calls instead (runtime memory.cpp, backend loader.cpp).
#pragma once
#include <stddef.h>
#include <sys/types.h>
#ifdef __cplusplus
extern "C" {
#endif
#define PROT_NONE 0
#define PROT_READ 1
#define PROT_WRITE 2
#define PROT_EXEC 4
#define MAP_SHARED 0x01
#define MAP_PRIVATE 0x02
#define MAP_FIXED 0x10
#define MAP_ANON 0x20
#define MAP_ANONYMOUS MAP_ANON
#define MAP_NORESERVE 0x4000
#define MAP_JIT 0
#define MAP_FAILED ((void*)-1)
void* mmap(void* address, size_t length, int protection, int flags, int fd, off_t offset);
int munmap(void* address, size_t length);
int mprotect(void* address, size_t length, int protection);
#ifdef __cplusplus
}
#endif
