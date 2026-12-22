# Referências

Os registros de atividade abaixo mostram a data do último push indicada pela API do GitHub na consulta de 20 de dezembro de 2026. Um push recente mede atividade, enquanto a maturidade e a compatibilidade dependem das funcionalidades e dos testes indicados.

## Recompilação e runtime

| Projeto | Licença declarada | Atividade | Avaliação |
| --- | --- | --- | --- |
| [HPCOS-GC-RECOMP](https://github.com/ant0-blase/HPCOS-GC-RECOMP) | GPL-3.0 | 2026-11-04 | Port experimental de `GHSE69` para desktop. Usa o ecossistema ExpansionPak e documenta alvos específicos. |
| [gc-recomp, hoje gekko-recomp](https://github.com/Producdevity/gekko-recomp) | GPL-3.0 | 2026-12-16 | Backends C++ e AArch64 direto. Usa Starlet e oferece frontend Linux/SDL2/GLES e runner para host. |
| [gcrecomp](https://github.com/sp00nznet/gcrecomp) | MIT, com componentes de terceiros listados no LICENSE | 2026-08-21 | Emissão C para Gekko. Documenta Windows/D3D11 e componentes de áudio em andamento. |
| [RecompCore](https://github.com/aharonahdoot/RecompCore) | GPL-2.0-or-later, segundo o README | 2026-07-21 | Núcleo para Dolphin com fallback. O upstream declara encerrada a iteração nesse repositório. |
| [GameCubeRecompiled](https://github.com/KaiserGranatapfel/GameCubeRecompiled) | CC0-1.0 no LICENSE, EULA adicional no README | 2026-06-30 | Emissão experimental de Rust e runtime mínimo. |
| [DolRecomp](https://github.com/ExpansionPak/DolRecomp) | GPL-3.0 | 2026-10-10 | Traduz DOL/REL com backend C e LLVM opcional. Usado como ferramenta local na revisão `02e27aca1c408cfcb2a4079a3a5b5ab3ae39d340`. |
| [ModernGekko](https://github.com/ExpansionPak/ModernGekko) | GPL-3.0 | 2026-09-17 | Runtime desktop do ecossistema [ExpansionPak](https://github.com/ExpansionPak). O projeto credita suporte macOS. |
| [Starlet](https://github.com/Producdevity/starlet) | GPL-3.0 | 2026-12-16 | Camada de GX, DSP, disco, cartão e controle. O backend gráfico documentado usa OpenGL ES 3.1. |

## Inspeção e engenharia reversa

| Projeto | Licença declarada | Atividade | Papel |
| --- | --- | --- | --- |
| [decomp-toolkit](https://github.com/encounter/decomp-toolkit) | Apache-2.0 | 2026-11-15 | Utilitários de formatos GameCube/Wii, incluindo discos e símbolos. |
| [dtk-template](https://github.com/encounter/dtk-template) | CC0-1.0 | 2026-11-15 | Template de projeto para decomp-toolkit. |
| [objdiff](https://github.com/encounter/objdiff) | Apache-2.0 | 2026-10-19 | Comparação de objetos e progresso de reconstrução. |
| [Ghidra](https://github.com/NationalSecurityAgency/ghidra) | Apache-2.0 | 2026-12-17 | Plataforma de análise binária. |
| [Dolphin](https://github.com/dolphin-emu/dolphin) | GPL-2.0-or-later | 2026-12-19 | Referência de execução GameCube/Wii em um emulador. |
| [gamecube-tools](https://github.com/devkitPro/gamecube-tools) | GPL-2.0 identificada na API | 2025-05-12 | Utilitários host para desenvolvimento GameCube/Wii. |

## Switch

| Projeto | Licença declarada | Atividade | Papel |
| --- | --- | --- | --- |
| [libnx](https://github.com/switchbrew/libnx) | ISC | 2026-12-16 | Runtime homebrew e serviços Horizon. O NRO usa libnx 4.12.0. |
| [deko3d](https://github.com/devkitPro/deko3d) | zlib | 2026-10-17 | API gráfica de baixo nível para Tegra X1. A amostra usa o console de texto da libnx. |
| [switch-examples](https://github.com/switchbrew/switch-examples) | Consultar por exemplo | 2026-02-01 | O repositório público está em `switchbrew`. Referência para inicialização, controle e empacotamento. |
| [pacman-packages](https://github.com/devkitPro/pacman-packages) | Por pacote | 2026-12-12 | Receitas do devkitPro. O sysroot local veio da [imagem devkita64 oficial](https://hub.docker.com/r/devkitpro/devkita64). |
| [switch-tools](https://github.com/switchbrew/switch-tools) | ISC | 2024-10-23 | `nacptool` e `elf2nro`, compilados no Mac a partir da v1.13.1. |

O repositório contém código da amostra e scripts de build. As ferramentas e bibliotecas de terceiros são preparadas em `.tools/` e as saídas ficam em `build/`.
