# Arquitetura da prova de conceito

1. `tools/make_fixture.py` grava duas rotinas PowerPC originais em uma seção de texto de um DOL mínimo big-endian.
2. O DolRecomp usa os endereços da seção e traduz as nove instruções para C. O CMake declara a geração como dependência do executável macOS.
3. `src/probe.c` confere a saída da rotina aritmética em `r3`. Para a rotina de memória, fornece um buffer em bytes à CPU do DolRecomp e compara a palavra gravada, os bytes vizinhos e o retorno por LR. Os três casos de memória cobrem o desvio tomado, o incremento com transporte entre bytes e o estouro de 32 bits. A amostra usa a implementação de memória do DolRecomp, sob GPL-3.0-or-later. [Implementação da CPU](https://github.com/ExpansionPak/DolRecomp/blob/02e27aca1c408cfcb2a4079a3a5b5ab3ae39d340/src/cpu/cpu.c)
4. `src/main.c` é a entrada no macOS. `src/switch_main.c` usa libnx para exibir o resultado e fechar com **+**. O build do Switch reaproveita a função gerada e o mesmo teste.

No Switch, Apple Clang gera objetos PIE para AArch64. LLD os liga ao sysroot de arquivos de destino, incluindo libnx, newlib e rotinas de suporte do GCC. O script local gera uma cópia do linker script da libnx com um segmento TLS explícito para o LLD. As relocações relativas ficam em RELA, formato que o inicializador da libnx implementa. O empacotamento usa `elf2nro` e inclui metadados criados com `nacptool`. [Inicializador e relocações da libnx](https://github.com/switchbrew/libnx/blob/v4.12.0/nx/source/runtime/dynamic.c)

O experimento do disco é independente do build. `tools/inspect_disc.py` abre o arquivo em modo de leitura e usa o cabeçalho da imagem para identificação.
