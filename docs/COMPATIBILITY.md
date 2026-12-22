# Compatibilidade

| Alvo | Verificação |
| --- | --- |
| MacBook Pro M1 Pro, 16 GB | Host `Darwin arm64`, macOS 27.2.1 build `26B131`, Apple Clang 21.0.0. |
| Prova de conceito macOS | Mach-O ARM64, nove casos aprovados, incluindo memória big-endian e retorno por LR. |
| DolRecomp no Mac | Backend C, CMake 4.2.3, 20 de 20 testes aprovados. |
| gekko-recomp no Mac | Build `GC_FRONTEND=OFF`, 15 de 15 testes aprovados, incluindo a emissão direta e o teste diferencial. |
| Ferramentas NRO no Mac | `elf2nro` e `nacptool` como Mach-O ARM64. LLD 20.1.2 executado via Zig 0.15.2. |
| Nintendo Switch 1 | O usuário confirmou a execução do NRO inicial. O ELF PIE AArch64 e o NRO 0.2.0 passaram na verificação dos cabeçalhos, segmentos e metadados. O novo build aguarda teste físico. |

As dependências são locais. O sysroot usa libnx 4.12.0, newlib 4.6.0.20260123-4 e suporte do GCC 15.2.0. Os binários Linux presentes na imagem OCI ficam fora da cadeia de execução. O script extrai somente os diretórios necessários ao build. [Imagem oficial do devkitPro](https://hub.docker.com/r/devkitpro/devkita64)
