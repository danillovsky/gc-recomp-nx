# Laboratório PowerPC → ARM64 (Azkaban NX)

Registro técnico do laboratório que deu origem ao gc-recomp-nx: a prova de conceito, o port de `GAZE69` no Mac e no Switch e os comandos para reproduzir cada etapa. A apresentação do programa está no [README](../README.md).

Prova de conceito de recompilação estática de um programa PowerPC original. O mesmo código gerado executa como aplicativo ARM64 no macOS e é incluído em um homebrew NRO de teste para Nintendo Switch.

## Port nativo da edição de GameCube

O alvo é *Harry Potter and the Prisoner of Azkaban* (`GAZE69`, EUA, revisão 0) em ARM64 no Switch 1. O build reproduzível do repositório ainda é o da prova de conceito abaixo. Com a autorização para analisar o código do jogo, o `main.dol` foi extraído em `build/native-extract/files/sys/main.dol` e traduzido para C em `build/native-recomp/generated/`. A tradução cobre 879.872 posições de instrução da seção principal, sem opcode desconhecido, e sinaliza possíveis alterações de código em tempo de execução. Essa etapa gera o código da CPU. Para chegar ao menu do jogo, ainda é preciso integrar memória, DVD/arquivos, GX/vídeo, DSP/áudio, controles, saves e inicialização ao Switch.

Para reproduzir a etapa de tradução a partir de uma imagem NKit ISO do disco, use o DolRecomp fixado pelo preparo `switch` e o NKit 3.2.4 instalado localmente em `.tools/nkit-3.2.4/`:

```sh
mkdir -p build/native-extract
.tools/nkit-3.2.4/nkit expand --input "caminho/do/jogo.nkit.iso" --output build/native-extract
.tools/dolrecomp-build/dolrecomp extract "build/native-extract/jogo.iso" build/native-extract/files
.tools/dolrecomp-build/dolrecomp --gamecube -j4 build/native-extract/files/sys/main.dol build/native-recomp
```

## Execução local no Mac

O jogo traduzido para ARM64 roda numa janela no Mac Apple Silicon, do menu principal ao gameplay no Expresso de Hogwarts. O `gekko-recomp` fixado (`d9e63cca2619129923ce924ae2c09bbf01cb3bf2`) traduz o código PowerPC do disco na primeira execução, e o seu runtime substitui o hardware do GameCube. O [patch experimental](../tools/patches/gekko-gaze69-host-experiment.patch) acrescenta o que esta edição exige:

- retorno `rfi` da configuração de memória virtual do SDK e a janela de 32 MB em `0x7E000000` mapeada como memória comum em `memory_init`, para o código traduzido e para o caminho de I/O;
- breakpoints do FIFO da GPU (`GXEnableBreakPt`), com parada, bit de status e interrupção do CP;
- contadores de desempenho `PMC1`–`PMC4`, que o jogo usa como relógio;
- o microcódigo de áudio AX desta edição (`249ff028`), atendido pelo modelo AX mais recente do Starlet;
- no Starlet: normais em U8/U16, cores decodificadas pelo formato (o campo de componentes é ignorado, como no Dolphin), o bit `fb_addprev` dos estágios indiretos e a coordenada de estágios que não amostram textura quando um estágio seguinte a soma (necessário para os vídeos EA MAD);
- no frontend: compilação no macOS, a configuração do jogo na chave do cache de tradução e L, R, C-stick e direcional no teclado.

A [configuração da edição](../tools/gaze69.cfg) acrescenta as sete funções que a descoberta automática omite: todas contêm a palavra de *assert* `0x00000001`. Elas são as únicas regiões de código do `.text` sem função conhecida. O runner local fica em [ports/gaze69](../ports/gaze69/main.cpp) e [tools/run_gaze69.sh](../tools/run_gaze69.sh) o executa com a ANGLE (`GAZE69_DISC` escolhe a imagem do disco).

O renderizador do Starlet exige OpenGL ES 3.1. No macOS, ele usa a ANGLE com backend Vulkan sobre SwiftShader, que desenha na CPU: na cena 3D o SwiftShader ocupa cerca de 3,6 núcleos e limita o jogo a 17–27 quadros/s, enquanto o código traduzido, a thread de GX e a de GL somam um quarto de núcleo. O backend Metal da ANGLE local usa a GPU, mas só oferece OpenGL ES 3.0. Com o MoltenVK no lugar do SwiftShader e o driver intermediário de [ports/gaze69/mac](../ports/gaze69/mac/mvk_one_queue_family.c), a ANGLE dá OpenGL ES 3.1 na GPU, mas o jogo ainda falha no primeiro shader (atributo inteiro com formato float); esse caminho está parado. As bibliotecas `libEGL.dylib`, `libGLESv2.dylib` e `libvk_swiftshader.dylib` foram copiadas para `.tools/angle/` de uma instalação local do Chromium Embedded Framework, com nome de instalação `@rpath/` e assinatura ad hoc. Os cabeçalhos GLES/EGL da Khronos ficam em `.tools/khronos/include/`. O SDL2 2.30.11 (SHA-256 `8b8d4aef2038533da814965220f88f77d60dfa0f32685f80ead65e501337da7f`) foi compilado do código-fonte em `.tools/sdl2/`.

Com o worktree do gekko-recomp preparado e o patch aplicado, conforme a seção seguinte:

```sh
.tools/python/bin/cmake -S ports/gaze69 -B build/azkaban-nx -DCMAKE_BUILD_TYPE=Release -DSTARLET_GLES_INCLUDE_DIR="$PWD/.tools/khronos/include" -DSTARLET_GLES_LIBRARY="$PWD/.tools/angle/libGLESv2.dylib" -DSDL2_INCLUDE_DIR="$PWD/.tools/sdl2/include/SDL2" -DSDL2_LIBRARY="$PWD/.tools/sdl2/lib/libSDL2-2.0.dylib"
.tools/python/bin/cmake --build build/azkaban-nx --target azkaban-nx --parallel 8
SDL_VIDEO_EGL_DRIVER="$PWD/.tools/angle/libEGL.dylib" SDL_VIDEO_GL_DRIVER="$PWD/.tools/angle/libGLESv2.dylib" ANGLE_DEFAULT_PLATFORM=vulkan VK_ICD_FILENAMES="$PWD/.tools/angle/vk_swiftshader_icd.json" build/azkaban-nx/azkaban-nx "caminho/do/jogo.rvz" build/run/saves build/run/cache --windowed
```

`--capture DIR --capture-every N` grava um quadro PPM a cada N campos de vídeo, e `--input "25:start,25.3:-"` aperta botões em horários fixos. Teclado: setas = analógico, Z = A, X = B, C = X, V = Y, Enter = Start, D = Z, A = L, S = R, I/J/K/L = C-stick, T/F/G/H = direcional. Sem `--windowed`, a janela abre em tela cheia, com o quadro 640×448 do jogo ampliado. Os vídeos da abertura (`eac_usa.mad` e `wb.mad`) e as cenas em tempo real aparecem corretos nas capturas; `intro.mad` e `attract.mad` não foram conferidos. Testes automáticos: `tools/playtest_input.py --seed N --seconds S` gera um roteiro de jogo aleatório e reproduzível para `GCRT_INPUT` (runner headless, ~6,7× o tempo real em tempo virtual) ou `--input` (frontend).

## Pacote para o Switch 1

O mesmo runtime e o mesmo frontend compilam para o Switch (Horizon, libnx). Ficam no build do Switch, sob `__SWITCH__`:

- a memória do jogo: o espaço de 4 GB é reservado com `virtmem`, e a RAM é mapeada em `0x80000000` e `0xC0000000` como o mesmo bloco de memória compartilhada (`svcMapSharedMemory`);
- o código traduzido: vai para a memória JIT da libnx (espelho gravável para copiar e relocar, espelho executável para rodar; exige Atmosphere);
- o resto: sem sinais, o rastreamento de escrita das texturas fica desligado e o perfilador também.

A camada de compatibilidade está em [ports/gaze69/switch](../ports/gaze69/switch): `sys/mman.h` e `dlfcn.h` mínimos, `nx_posix.cpp` e `nx_compat.h`. O mapeamento dos controles vem de `controls.ini` (padrão: os botões de face nas posições do controle do GameCube, que é como o jogo os desenha na tela: A embaixo, B à esquerda, X à direita e Y em cima; Start = +, Z = R, L = ZL, R = ZR). O SDL do Switch nomeia os botões pela posição, como num controle de Xbox (o "a" do SDL é o B do Switch), por isso o arquivo liga `a = a`, `b = x`, `x = b` e `y = y`; para as letras do próprio Switch, `a = b`, `b = a`, `x = y` e `y = x`. A imagem preenche a tela no formato dela: 16:9 no Switch (`settings.ini`, `widescreen = 0` volta ao 4:3) e o formato da tela do Mac em tela cheia (`GCRT_WIDESCREEN=0` volta ao 4:3). Cada thread longa informa seu papel (`starlet/thread_role.hpp`) e o Switch a coloca num núcleo: o código do jogo fica com o núcleo 0, a decodificação GX com o 1 e o envio ao GL com o 2; o timer do jogo e o áudio ficam acima da thread com que dividem o núcleo; os compiladores de shader usam a menor prioridade em qualquer núcleo. Como o Mesa do Switch não tem binários de programa e trava ao compilar num segundo contexto, os shaders da `programs.list` são compilados a cada abertura, atrás da barra de progresso, no contexto do próprio renderizador, e ficam em memória; os que faltam na lista são compilados no primeiro draw e entram nela (`settings.ini`: `prebuilt_shaders = 0` desliga, `background_shaders = 1` tenta o segundo contexto, `one_core = 1` mantém as threads de serviço no núcleo 0). No Mac, `GCRT_PREBUILT_SHADERS=1 STARLET_PROGRAMS_IN_MEMORY=1` testa esse mesmo modo; para medição, `GCRT_TIME_SCALE=K` (com `GCRT_TIME_SCALE_FROM=segundos`) faz o relógio do jogo andar K vezes mais rápido, o que deixa ao Mac 1/K do tempo por quadro, e `STARLET_GL_NO_SUBMIT=1` tira as chamadas de draw da thread de GL. Se o jogo ficar 15 s sem retrace, o log ganha a pilha de cada thread, e com 30 s o processo fecha. O analógico direito gira a câmera para o lado em que é empurrado; `c_stick_x = normal` ou `c_stick_y = normal` no `controls.ini` devolve o sentido original do jogo. Enquanto a otimização durar, o log traz o amostrador (`profile = 0` desliga) e o modo de CPU acelerada fica desligado, porque no console ele deixou a GPU lenta (`cpu_boost = 1` liga, `2` alterna a cada 20 s); `sync_stats = 1` liga as esperas entre threads `cp_sync_break = 1` devolve a interrupção do breakpoint do FIFO à escrita, `cp_sync_counters = 1` devolve a espera nas leituras dos contadores de desempenho do CP e `gx_copy_lists = 1` devolve a cópia das display lists, como eram antes; `tools/switch-transfer/debug/profile_symbols.py ELF log` traduz as linhas `profile` e lista as funções do jogo sob o código traduzido.

```sh
bash tools/build_switch_gaze69.sh
GAZE69_KEYS=ProdKeys/prod.keys GAZE69_DISC="caminho/do/jogo.rvz" bash tools/build_switch_nsp.sh
```

O primeiro comando usa clang, o `ld.lld` e o `llvm-ar` do pacote Zig e o sysroot do devkitPro (libnx, SDL2, EGL/GLES do mesa), e gera o NRO com a capa `build/switch-sd/icon.jpg` (256×256). O segundo compila o nx-hbloader apontado para `sdmc:/switch/azkaban-nx/azkaban-nx.nro`, gera o NSP *forwarder* com o hacBrewPack e as chaves do próprio console, e monta `build/switch-package/`: a pasta `switch/` para a raiz do cartão, o `.nsp` para instalar e um `LEIA-ME.txt`. As ferramentas ficam em `.tools/`: `bin/{elf2nso,npdmtool}` compiladas do switch-tools com `lz4.c` 1.10.0, `nx-hbloader` (switchbrew) e `hacBrewPack` (espelho `rlaphoenix/hacBrewPack` do repositório original de The-4n). O teste no console ainda não foi feito.

## Switch Transfer (Mac ↔ Switch pelo USB)

[tools/switch-transfer](../tools/switch-transfer) é um app nativo do Mac (SwiftUI) que fala MTP direto pelo framework `IOUSBHost`, sem bibliotecas externas, com o DBI do Switch em "Run MTP responder". Ele tem duas abas:

- **Cartão SD:** os armazenamentos do Switch ("1: SD Card", "7: Saves" etc.), com navegação por pastas. Arquivos e pastas arrastados do Finder vão para a pasta aberta, com substituição de nomes iguais depois de confirmação. Há também Enviar…, Baixar…, Nova pasta, Renomear e Apagar (com confirmação; não há lixeira no cartão).
- **Instalar jogos:** uma fila de `.nsp`, `.nsz`, `.xci` e `.xcz` enviada ao armazenamento "SD Card install" (ou "NAND install") do DBI, que instala cada arquivo ao recebê-lo, com progresso por arquivo.

O menu Azkaban NX envia o pacote para `sdmc:/switch/azkaban-nx`. O botão Conectar encerra o `ptpcamerad` (Captura de Imagem), que o macOS reinicia e que prende todo aparelho MTP, e abre a interface antes dele. O ícone é o do disco externo USB do próprio macOS, copiado no build e fora do repositório.

```sh
bash tools/switch-transfer/build.sh
```

O app fica em `build/switch-transfer/` e uma cópia em `Azkaban NX/`. A leitura foi testada com o DBI do usuário (8 armazenamentos e a raiz do cartão). Envio, download, renomear, apagar e instalação ainda não foram testados no console.

## Diagnóstico do runtime

O primeiro teste da edição `GAZE69` reconheceu 20.982 funções e parou em `rfi` no endereço `0x801B2574`. Os passos que levaram até o menu estão em [PROGRESS.md](PROGRESS.md).

O relatório e a imagem ARM64 gerada nesse teste ficam em `build/gaze69-triage/`. Para repetir o diagnóstico base com a instalação local fixada:

```sh
python3 -I .tools/gekko-recomp/tools/triage.py --bin .tools/gekko-build --work build/gaze69-triage --seconds 5 "caminho/do/jogo.rvz"
```

Para repetir o experimento de host, mantenha o checkout fixado do gekko-recomp intacto e aplique o patch em um worktree isolado de `.tools/`. O comando usa a imagem RVZ do disco:

```sh
git -C .tools/gekko-recomp worktree add --detach ../gekko-experiment d9e63cca2619129923ce924ae2c09bbf01cb3bf2
git -C .tools/gekko-experiment submodule update --init --recursive --depth 1
git -C .tools/gekko-experiment apply "$PWD/tools/patches/gekko-gaze69-host-experiment.patch"
.tools/python/bin/cmake -S .tools/gekko-experiment -B build/gekko-experiment -DCMAKE_BUILD_TYPE=Release -DGC_TESTS=OFF -DGC_FRONTEND=OFF -DSTARLET_GLES=OFF
.tools/python/bin/cmake --build build/gekko-experiment --target gc-headless-gcbe --parallel 6
.tools/gekko-build/gcbe --disc "caminho/do/jogo.rvz" --config tools/gaze69.cfg --virtual-time --out build/gaze69-triage/with-extra-function.gcbe
GCBE_BLOB="$PWD/build/gaze69-triage/with-extra-function.gcbe" GCRT_VIRTUAL_TIME=1 GCRT_SAVES="$PWD/build/gaze69-triage/extra-function-saves" build/gekko-experiment/gc-headless-gcbe "caminho/do/jogo.rvz" 120
```

A via oficial de publicação de títulos requer acesso de desenvolvimento para Nintendo Switch. O laboratório usa o Homebrew Menu, que lê o nome e o ícone embutidos no NRO. A instalação abaixo é da prova de conceito. [Nintendo Developer Portal](https://developer.nintendo.com/register) · [Instalação de NRO no Homebrew Menu](https://www.switchbrew.org/wiki/Homebrew_Applications)

## macOS Apple Silicon

Use Xcode com as ferramentas de linha de comando, Git, Python 3.11 ou posterior e acesso à rede para preparar as ferramentas locais.

```sh
bash tools/setup.sh
.tools/python/bin/cmake -S . -B build/host -DCMAKE_BUILD_TYPE=Release
.tools/python/bin/cmake --build build/host
.tools/python/bin/ctest --test-dir build/host --output-on-failure
build/host/ppc-probe
```

O programa deve imprimir `PASS PowerPC -> ARM64 (9 cases)`. São seis casos de aritmética e três de leitura e escrita big-endian com desvio condicional.

## Prova de conceito no Nintendo Switch

```sh
bash tools/setup.sh switch
bash tools/build_switch.sh
```

O primeiro preparo baixa uma camada oficial de aproximadamente 373 MB para obter as bibliotecas de destino. O build gera e verifica `build/switch/ppc-probe.nro`. Para o teste físico em um Switch 1 preparado para homebrew, copie esse arquivo para a pasta `switch/` do cartão e abra **PowerPC ARM64 Probe** no Homebrew Menu. Confira se a tela indica **9 cases** e pressione **+** para sair.

## Disco local

```sh
python3 tools/inspect_disc.py "caminho/do/arquivo-do-disco"
```

O relatório registra a identificação e os hashes. Os arquivos do disco e as saídas geradas ficam fora do Git. [Relatório de viabilidade](RESEARCH.md)
