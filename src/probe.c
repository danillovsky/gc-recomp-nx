#include <inttypes.h>
#include <stdio.h>
#include <string.h>

#include "generated.h"
#include "probe.h"

int run_probe(void)
{
    const uint32_t return_pc = 0x80004000u;
    static const struct {
        uint32_t input;
        uint32_t expected;
    } arithmetic_cases[] = {
        {0, 7},
        {1, 10},
        {9, 34},
        {0x7fffffffu, 0x80000004u},
        {0x80000000u, 0x80000007u},
        {UINT32_MAX, 4},
    };

    const size_t arithmetic_count = sizeof(arithmetic_cases) / sizeof(arithmetic_cases[0]);
    for (size_t i = 0; i < arithmetic_count; i++) {
        CPUState cpu = {
            .pc = 0x80003100u,
            .lr = return_pc,
            .downcount = 100,
        };
        cpu.gpr[3] = arithmetic_cases[i].input;
        func_80003100(&cpu);
        if (cpu.gpr[3] != arithmetic_cases[i].expected || cpu.pc != return_pc) {
            printf("FAIL input=%08" PRIx32 " result=%08" PRIx32
                   " expected=%08" PRIx32 " return_pc=%08" PRIx32 "\n",
                   arithmetic_cases[i].input, cpu.gpr[3], arithmetic_cases[i].expected, cpu.pc);
            return 1;
        }
    }

    static const struct {
        const char *name;
        uint8_t input[4];
        uint8_t expected[4];
    } memory_cases[] = {
        {"zero branch", {0, 0, 0, 0}, {0, 0, 0, 0}},
        {"increment with carry", {0x01, 0x23, 0x45, 0xff}, {0x01, 0x23, 0x46, 0}},
        {"32-bit wrap", {0xff, 0xff, 0xff, 0xff}, {0, 0, 0, 0}},
    };
    const size_t memory_count = sizeof(memory_cases) / sizeof(memory_cases[0]);
    for (size_t i = 0; i < memory_count; i++) {
        uint8_t ram[9] = {0, 0, 0, 0, 0xa5, 0xa5, 0xa5, 0xa5, 0x5a};
        memcpy(ram, memory_cases[i].input, 4);
        CPUState cpu = {
            .pc = 0x8000310cu,
            .lr = return_pc,
            .downcount = 100,
            .ram = ram,
            .ram_size = sizeof(ram),
        };
        cpu.gpr[3] = GC_RAM_BASE;
        func_80003100(&cpu);

        if (memcmp(ram + 4, memory_cases[i].expected, 4) != 0 ||
            memcmp(ram, memory_cases[i].input, 4) != 0 ||
            ram[8] != 0x5a || cpu.pc != return_pc || cpu.exception != 0) {
            printf("FAIL memory %s: word=%02x%02x%02x%02x return_pc=%08" PRIx32
                   " exception=%08" PRIx32 "\n",
                   memory_cases[i].name, (unsigned)ram[4], (unsigned)ram[5],
                   (unsigned)ram[6], (unsigned)ram[7], cpu.pc, cpu.exception);
            return 1;
        }
    }

    printf("PASS PowerPC -> ARM64 (%zu cases)\n", arithmetic_count + memory_count);
    return 0;
}
