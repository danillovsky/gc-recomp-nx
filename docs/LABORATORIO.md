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

## Segundo port: Chamber NX (`GHSE69`)

*Harry Potter and the Chamber of Secrets* (`GHSE69`, EUA, revisão 0) é o segundo jogo. Ele usa o mesmo gekko-recomp com os mesmos patches, mais um:

- [gekko-ghse69-gather-reset.patch](../tools/patches/gekko-ghse69-gather-reset.patch): uma escrita no registrador WPAR (`mtspr 921`) zera o buffer aberto do *write-gather pipe*, como no console. O jogo monta cada display list duas vezes, chama `GXResetWriteGatherPipe` antes de cada passada e compara os dois tamanhos; sem o zeramento, os bytes que sobravam no buffer faziam os tamanhos diferirem em 32 bytes, e o jogo parava no laço `**LOCKUP**` de `80006e68`, depois do primeiro quadro.

O resto veio pronto: a descoberta automática acha as 7.714 funções do executável (as duas regiões de código sem função são stubs que nada referencia, por isso [tools/ghse69.cfg](../tools/ghse69.cfg) não tem diretivas), e o microcódigo de áudio (`64bc6168`) é o "early AX" que o Starlet já atende.

O port fica em [ports/ghse69](../ports/ghse69): um `main.cpp` que só descreve o jogo, o `port.env` com os nomes e o ID do título, e os arquivos do cartão em `switch/`. O runner comum está em [ports/common](../ports/common) (`port.cpp` é o runner do `GAZE69` com os nomes do jogo como parâmetro; `port.cmake` é o build). A camada do Switch e o arquivo de toolchain ainda são os de `ports/gaze69`, usados no lugar.

```sh
.tools/python/bin/cmake -S ports/ghse69 -B build/chamber-nx -DCMAKE_BUILD_TYPE=Release -DSTARLET_GLES_INCLUDE_DIR="$PWD/.tools/khronos/include" -DSTARLET_GLES_LIBRARY="$PWD/.tools/angle/libGLESv2.dylib" -DSDL2_INCLUDE_DIR="$PWD/.tools/sdl2/include/SDL2" -DSDL2_LIBRARY="$PWD/.tools/sdl2/lib/libSDL2-2.0.dylib"
.tools/python/bin/cmake --build build/chamber-nx --target chamber-nx --parallel 8
PORT_DISC="caminho/do/jogo.iso" bash tools/run_port.sh ghse69 --windowed
bash tools/build_switch_port.sh ghse69
PORT_KEYS=ProdKeys/prod.keys PORT_DISC="caminho/do/jogo.iso" bash tools/build_switch_port_nsp.sh ghse69
```

`tools/run_port.sh` guarda os saves e o cache de tradução em `build/run-ghse69/`. O build do Switch sai em `build/ghse69/`: o NRO em `switch-sd/switch/chamber-nx/` (já conferido por `tools/verify_switch.py`) e o pacote do cartão em `switch-package/`. No cartão tudo fica em `sdmc:/switch/chamber-nx/`, e as chaves do `settings.ini` são as mesmas do Azkaban NX. A capa do NRO e do NSP é `build/ghse69/icon.jpg` (256×256), fornecida pelo usuário e fora do repositório. A imagem NKit do disco é lida direto, sem expandir.

**Imagem 16:9.** O jogo monta toda vista numa função (`80037624`): do campo de visão vertical e da proporção da vista (4/3 no jogo) ele tira o meio-ângulo horizontal, `atan2(proporção, 1/tan(fov/2))`, e desses ângulos saem a projeção e o teste do que está fora da tela. Só alargar a projeção no renderizador mostra as faixas laterais que o jogo já descartou, e objetos perto das bordas somem. O port ([ports/ghse69/main.cpp](../ports/ghse69/main.cpp), `wide_camera`) troca o `1` dessa fórmula (`801e25bc`, lido só por essa função) por 3/4 depois de conferir quatro palavras de código da revisão 0; o jogo passa a desenhar e a descartar para a tela larga, com a mesma altura. `wide_camera = 0` no `settings.ini` volta ao alargamento do renderizador. Para medir no Mac, `GHSE69_CAMERA=1` grava a proporção e os ângulos da vista a cada 5 s, e `GHSE69_CAMERA=ab` alterna os dois métodos a cada 2 s, para comparar capturas da mesma cena (`GCRT_WINDOW_SIZE=1280x720`, `--capture-every 30`; a imagem "pula" a cada troca).

No Mac, com `--input "32:start,32.3:-,40:a,40.3:-,…"` (Start no título e A a cada 8–10 s), o jogo passa pelos avisos legais, pelo título, pelo menu, pelo carregamento e pela cena d'A Toca e chega ao controle do Harry perto de 190 s.

## Texturas em alta resolução

Vale para todos os ports: o renderizador troca as texturas do jogo pelas imagens de um pacote, `textures.hdpack`, que fica na pasta do jogo (ao lado do NRO no cartão, `build/run-<id>/` no Mac; no Azkaban NX do Mac, `build/run/`). O pacote é feito no Mac; o console só lê e desenha.

- [gekko-hd-textures.patch](../tools/patches/gekko-hd-textures.patch): o módulo `starlet::gx::hd` (`hd_textures.hpp`/`.cpp`) e os pontos de `direct.cpp` e do frontend que o usam. É um patch à parte, aplicado depois dos outros: `git -C .tools/gekko-experiment apply ../../tools/patches/gekko-hd-textures.patch`.
- [tools/hd-textures](../tools/hd-textures): `hdpack`, a ferramenta que amplia as texturas e monta o pacote (macOS 26 ou mais novo; `bash tools/hd-textures/build.sh`).
- `ports/<id>/textures.rules`: as texturas que cada jogo pede em 4x.

**Como o jogo acha a imagem.** A chave de cada textura é um hash do seu conteúdo: formato, tamanho, os bytes do nível 0 como estão na memória do jogo e a paleta. Não depende do endereço nem do arquivo de onde veio, então a mesma textura é reconhecida em qualquer fase e em qualquer build. O pacote tem um índice ordenado por chave e, depois, as imagens. O jogo desenha primeiro com a textura original; uma thread lê a imagem do pacote e, quando ela chega, o renderizador troca. Texturas que o jogo reescreve (vídeos, cópias da tela) não entram.

**O que o pacote guarda.** Cada imagem tem a ampliação nos níveis de cima e **a textura original no nível `shift`** (1 para 2x, 2 para 4x); abaixo dela, as reduções. O amostrador ganha a faixa de LOD correspondente: onde o jogo mostra a textura do tamanho original ou menor, o resultado é o de antes; a ampliação só aparece onde os texels são maiores que os pixels. As imagens são BC1 (opacas) ou BC3 (com alfa), que o driver do Switch e o ANGLE do Mac aceitam (`GL_EXT_texture_compression_s3tc`, conferido na primeira imagem; sem a extensão, o runtime descomprime para RGBA8). O CMPR do GameCube já é o mesmo esquema de blocos do BC1.

**Como as imagens são feitas.** `hdpack` usa o ampliador de super-resolução do macOS (`VTSuperResolutionScaler`, 4x; o 2x é o 4x reduzido à metade), com uma borda copiada conforme o modo de repetição da textura, para as emendas continuarem fechando. O alfa é ampliado em separado, e a cor média de cada vizinhança da ampliação é corrigida para a da original, para o ampliador não mudar cor nem brilho.

**Fatores.** A ordenação automática usa o estado de desenho gravado junto com cada textura:

| Classe | Como é reconhecida | Fator |
|---|---|---|
| `ui` | projeção ortográfica | 4x (as que enchem a tela ficam como estão) |
| `world` | o resto: paredes, pisos, roupas, objetos | 2x |
| `cutout` | teste de alfa com transparência: vegetação, grades | 2x |
| `effect` | mistura aditiva ou formato de intensidade: partículas, brilhos | 2x; as menores que 32 px e as maiores que 128 px ficam como estão |
| `distant` | sem teste nem escrita de profundidade: céu | 2x; acima de 256 px ficam como estão |

Rostos, livros, quadros e placas não se distinguem pelo estado de desenho: vão em `ports/<id>/textures.rules`, uma chave por linha com o fator 4. Lightmaps não são ampliados: a tabela não dá fator para eles, e as texturas grandes desenhadas com mistura (sombras, filmes) caem em `effect` e ficam como estão. Texturas lisas, menores que 8 px ou do tamanho da tela ficam de fora, e nenhuma imagem passa de 1024 px.

**Passo a passo.**

```sh
# 1. Coletar: o jogo grava cada textura estável que desenha, com o estado de desenho.
GCRT_TEXTURE_DUMP="$PWD/build/ghse69/textures/play.dump" GCRT_HD_TEXTURES=0 PORT_DISC="caminho/do/jogo.iso" bash tools/run_port.sh ghse69 --windowed
# 2. Olhar: lista, folha de contato numerada e comparação de uma textura (original | bilinear | ampliada).
build/hd-textures/hdpack list build/ghse69/textures/play.dump
build/hd-textures/hdpack sheet folha.png --class world build/ghse69/textures/play.dump
build/hd-textures/hdpack view CHAVE comparacao.png --rules ports/ghse69/textures.rules build/ghse69/textures/play.dump
# 3. Montar: aceita vários despejos; --cache guarda as ampliações entre execuções.
build/hd-textures/hdpack build build/ghse69/textures/textures.hdpack --rules ports/ghse69/textures.rules --cache build/ghse69/textures/cache --report build/ghse69/textures/report.txt build/ghse69/textures/*.dump
# 4. Usar: na pasta do jogo, ou por variável.
GCRT_HD_TEXTURES="$PWD/build/ghse69/textures/textures.hdpack" PORT_DISC="caminho/do/jogo.iso" bash tools/run_port.sh ghse69 --windowed
```

No cartão, as mesmas opções ficam no `settings.ini`: `hd_textures = 0` ignora o pacote e `texture_dump = 1` grava `textures.dump` na pasta do jogo (só as texturas que o pacote ainda não tem). `GCRT_HD_TEXTURES_AB=N` alterna a cada N quadros entre a ampliação e os texels originais, para comparar na mesma cena. O log tem linhas `hd textures:` com o pacote lido, o que foi despejado e quantas imagens foram usadas.

**Limites.** O jogo continua desenhando na resolução do GameCube e a tela amplia o quadro pronto, então a textura maior só rende onde ela aparece ampliada (perto da câmera, rostos em cena, menus com arte pequena). O pacote só cobre o que foi visto em jogo durante a coleta. Pacotes e despejos são derivados do disco e ficam fora do Git, em `build/`.

## Resolução interna e filtro anisotrópico

Vale para todos os ports: o renderizador desenha o EFB maior do que o do console e escolhe a escala enquanto o jogo roda. É o que dá ganho visível de nitidez; as texturas ampliadas passam a aparecer em mais lugares porque o jogo pede níveis maiores.

- [gekko-gp-fifo.patch](../tools/patches/gekko-gp-fifo.patch), [gekko-wide-aspect.patch](../tools/patches/gekko-wide-aspect.patch) e [gekko-ia8-intensity-copy.patch](../tools/patches/gekko-ia8-intensity-copy.patch) vêm depois deste, nessa ordem (seção "Aplicativo de Mac").
- [gekko-auto-analysis.patch](../tools/patches/gekko-auto-analysis.patch) é o último: a análise automática do runner genérico (seção "Aplicativo de Mac: GC Recomp NX").
- [gekko-render-scale.patch](../tools/patches/gekko-render-scale.patch): aplicado depois do `gekko-hd-textures.patch`: `git -C .tools/gekko-experiment apply ../../tools/patches/gekko-render-scale.patch`. Mexe em `renderer.cpp`, `direct.cpp`, `raster.hpp`, nos limites do renderizador e no frontend, e traz `render_scale.hpp`/`.cpp` com as configurações e o controlador.
- `ports/common/switch/IMAGEM.txt`: o guia que vai no pacote do cartão.

**Escala.** `GlesLimits::render_scale` é dada em meios do tamanho do EFB: 2 é 640x480, 3 é 960x720, 4 é 1280x960, até 6. Com ela em zero o renderizador fica como era, inclusive nos shaders internos. O divisor antigo (`render_divisor = 2`, metade da resolução) virou o caso 1/2 da mesma escala (`RenderScale{num, den}` em `raster.hpp`).

**O que acompanha a escala.** Os alvos do EFB (cor, profundidade e a faixa abaixo do quadro), o viewport e o scissor de cada draw, as limpezas, a tabela de névoa por coluna e o XFB: acima de 1x ele guarda os pixels renderizados em vez de 640x480 e é mostrado com filtro linear. O filtro vertical da cópia para o XFB é deixado de fora nesse caso, porque borraria linhas do tamanho de um pixel do EFB.

**O que fica no tamanho do console.** As cópias do EFB para texturas (reflexos, sombras, efeitos de tela) e as leituras de pixel do jogo: os shaders que leem o EFB por pixel do console convertem a coordenada pela largura da textura. Com a escala acima de 1x os tiles da faixa são copiados pelo caminho geral, como já acontecia com o divisor.

**Troca durante o jogo.** `GlesRenderer::set_render_scale` enfileira a troca entre quadros: a thread GL cria alvos do tamanho novo, desenha neles a cor e a profundidade que os antigos tinham e segue. Não há recompilação de shader nem perda do quadro.

**Ajuste automático.** `RenderScaleControl` não tem como saber se quem limita os quadros é a CPU ou a GPU, então decide por tentativa, medindo o intervalo entre quadros exibidos (média de 24 quadros, 8 descartados depois de cada troca):

| Situação | O que faz |
|---|---|
| Escala inicial acima do mínimo | compara uma vez com o degrau de baixo |
| Passou o tempo de espera e os quadros estão estáveis | sobe um degrau; mantém se os quadros não ficarem 4% mais longos, senão volta e dobra a espera (8 s até 120 s) |
| Dois intervalos seguidos 6% acima do menor já visto na escala | desce um degrau; mantém se os quadros ficarem 5% mais curtos (e tenta descer de novo), senão volta e aceita o ritmo novo |

Uma cena limitada pela CPU não perde resolução: descer não encurta os quadros e o controlador volta. Uma cena limitada pela GPU desce até onde descer ainda ajuda.

**Configuração.** No `settings.ini` da pasta do jogo, ou pelas variáveis de ambiente no Mac:

| Chave | Variável | Valores |
|---|---|---|
| `render_scale` | `GCRT_RENDER_SCALE` | `auto` (padrão), `0.5`, `1`, `1.5`, `2`, `2.5`, `3` |
| `render_scale_max` | `GCRT_RENDER_SCALE_MAX` | teto do `auto`; padrão `1.5` |
| `anisotropy` | `GCRT_ANISOTROPY` | `1` (desligado) a `16`; padrão `4` |

`GCRT_RENDER_SCALE_AB=N`, com `auto`, alterna entre 1x e o teto a cada N campos em vez de usar o controlador: serve para comparar a mesma cena nas duas escalas e para exercitar a troca.

**Filtro anisotrópico.** Aplicado aos amostradores com filtro linear quando o driver oferece `GL_EXT_texture_filter_anisotropic`; o log diz o que o driver aceita (`anisotropy: the driver takes up to N`) ou que a extensão falta. O ANGLE do Mac aceita até 16.

**Limites.**

- No Mac os gráficos são desenhados na CPU (SwiftShader): mais pixels sempre custam quadros, e o controlador volta para 1x. O Mac confere a imagem e a lógica; o desempenho só o Switch mostra.
- A névoa com ajuste por coluna usa uma tabela de 10 entradas a cada 32 pixels renderizados. Acima de 1x ela não alcança as bordas do quadro e a última entrada vale dali em diante.
- Com `auto`, as leituras de pixel por snapshot ficam na metade da resolução do console (um texel de snapshot precisa cobrir um número inteiro de pixels em todas as escalas).
- Menus e textos em 2D continuam esticados no 16:9; só ganham bordas mais limpas.

**Testes.** `starlet_gx_render_scale` cobre a escala, a leitura das configurações e o controlador contra uma máquina simulada (limitada pela tela, pela GPU e pela CPU). `starlet_gx_gles_renderer` ganhou `above_console_size`, com o GL simulado. Esse segundo só compila com `-DSTARLET_GLES_INCLUDE_DIR=.tools/khronos/include`, e na árvore com os patches precisa de três funções GL vazias que o simulador não tem (`glFinish`, `glGetFloatv`, `glCompressedTexSubImage2D`).

## Aplicativo de Mac: GC Recomp NX

Um aplicativo que leva da imagem do disco à pasta do cartão do Switch, sem linha de comando e sem as ferramentas instaladas: os runners, o tradutor, a ANGLE e a SDL2 vão dentro dele. Código em [tools/recomp-app](../tools/recomp-app) (SwiftUI); o trabalho é feito por dois programas do runner comum, o [tradutor de linha de comando](../ports/common/translate.cpp) e o [runner genérico](../ports/generic).

**O que o app faz.** Recebe a imagem (`.iso`, `.gcm` ou `.rvz`) ou um `.zip`/`.7z` com ela dentro, arrastado ou escolhido, lê o ID do jogo e escolhe o runner: o port do jogo, se houver (`GAZE69`, `GHSE69`), ou o genérico. Depois:

1. **Recompilar:** traduz o código PowerPC do disco para ARM64, já na forma que o runner do Switch aceita, e mostra quantas funções e quanto código saíram.
2. **Gerar a pasta do Switch:** grava `<nome> (<ID>)/switch/<pasta>/` com o NRO, a configuração, `controls.ini`, os guias, `cache/<ID>.gcbe` (o código traduzido) e, se pedido, a imagem do disco. Um `textures.hdpack` que esteja na pasta do jogo no Mac vai junto.
   Com as chaves do console, grava ao lado o NSP (o ícone do menu do Switch), com a capa do jogo.
3. **Enviar ao Switch:** manda a pasta para `sdmc:/switch/<pasta>/` pelo cabo USB, com o DBI em "Run MTP responder", e pode entregar o NSP ao "SD Card install" do DBI.
4. **Testar no Mac:** abre o jogo com o runner do Mac, em janela ou tela cheia. Com "Gravar as texturas" marcado, o jogo grava em `textures/mac.dump` cada textura que mostra (as que o pacote já tem não são gravadas de novo).
5. **Texturas ampliadas (upscale):** monta o `textures.hdpack` do jogo a partir de todas as gravações, com o `hdpack` levado no app (macOS 26 ou mais novo): as mesmas classes e fatores da seção "Texturas ampliadas", mais o `textures.rules` do port, se houver (um `textures.rules` na pasta do jogo no Mac tem precedência). As gravações são a do Mac, a do console ("Buscar gravação no Switch" lê `switch/<pasta>/textures.dump` do cartão pelo MTP, sem escrever nada) e arquivos trazidos à mão. O pacote fica ao lado dos saves, onde o runner do Mac o lê, e entra na pasta do passo 2 na próxima vez que ela for gerada. As ampliações ficam em `textures/cache/`, então montar de novo com mais gravações só amplia o que é novo.

A resolução interna maior e o filtro anisotrópico não são um passo: estão no runtime de todo runner que o app leva, o genérico inclusive.

Saves, cache, capa e configurações de cada jogo no Mac ficam em `~/Library/Application Support/GC Recomp NX/<ID>/`.

**Arquivos compactados.** O app lista o arquivo com o `tar` do macOS (libarchive), que reconhece `.zip` e `.7z` pelo conteúdo e não pela extensão, escolhe a maior imagem de disco de dentro e a extrai para `~/Library/Application Support/GC Recomp NX/Discos/<nome do arquivo>/`. Uma segunda abertura do mesmo arquivo (mesmo caminho, tamanho e data) reaproveita a extração. Cada imagem extraída ocupa o tamanho do disco (1,2 a 1,4 GB nos jogos vistos) e fica lá até ser apagada à mão.

**NSP.** É um *forwarder*: um título instalável que só abre o NRO do cartão. O app o monta com as ferramentas que leva dentro (`elf2nso`, `npdmtool`, `nacptool`, `hacbrewpack`) e um carregador (nx-hbloader) compilado uma vez, no qual grava o caminho do NRO do jogo. Detalhes:

- **Chaves.** O `hacbrewpack` precisa de `header_key` e `key_area_key_application_XX` do console. O app pede o `prod.keys` (procura antes em `~/.switch/prod.keys`, ao lado do app e em `ProdKeys/` ao lado da pasta do app), copia só essas linhas para uma pasta temporária privada e a apaga ao terminar. As chaves não entram no app, na pasta gerada nem no Git.
- **Capa.** A do port (a que o NRO do jogo já traz) ou, num jogo sem port, uma capa desenhada com o nome e o ID. "Trocar capa…" aceita qualquer imagem, que o app corta em quadrado e grava como JPEG de 256×256 em `<ID>/capa.jpg`.
- **Título.** Os ports usam o ID de título de sempre (`01005a0e69a00000` e `01005a0e69b00000`), então o NSP do app substitui o instalado. Um jogo sem port recebe `0100` + os oito primeiros dígitos do SHA-1 de `gc-recomp-nx:<ID>` + `0000`.

**Envio ao Switch.** O app usa o mesmo código MTP do Switch Transfer (`tools/switch-transfer/Sources/MTP.swift` e `Store.swift`). Cria `switch/<pasta>` quando falta, substitui arquivos de mesmo nome, não toca em `saves/`, no `settings.ini` nem num `controls.ini` que já esteja no cartão, pula a imagem do disco se já houver uma do mesmo tamanho, e lê de volta os arquivos de até 64 MB para comparar byte a byte (os maiores, pelo tamanho).

**Tradução feita no Mac para o Switch.** O runner do Switch traduz o disco na primeira abertura; o app faz essa tradução antes. `gcnx-translate` monta a mesma chave que o runner confere (o executável, os módulos do disco e os bytes da configuração) e gera a imagem com as verificações de acesso a hardware que o Horizon exige (`--switch`). Conferido: a imagem para o Mac sai idêntica, byte a byte, à que o runner do Mac grava sozinho, e as imagens para o Switch têm o mesmo tamanho das que o console gerou nos dois jogos (18.684.784 bytes no `GHSE69`, 34.014.416 no `GAZE69`). Falta ver no console se ele aceita a imagem; se não aceitar, ele traduz de novo, como antes.

**Runner genérico (`ports/generic`, `gc-nx`).** É o runner comum sem nada de um jogo: aceita qualquer disco e vive no Switch na pasta de onde o NRO foi aberto (o app usa `sdmc:/switch/gcnx-<id>/`). O que um port declara à mão, ele descobre sozinho, nas frentes abaixo. Todas ficam em [gekko-auto-analysis.patch](../tools/patches/gekko-auto-analysis.patch) e só valem para o runner genérico; os ports continuam traduzindo como antes, byte a byte.

- **Funções que a descoberta deixa de fora.** A análise do tradutor (`recompiler/analysis.cpp`) percorre cada trecho de código entre duas funções achadas e o corta em funções: do primeiro opcode até o retorno que nenhum desvio anterior salta. A palavra `0x00000001` (um assert compilado, que faz a descoberta rejeitar a função inteira) conta como código; um trecho que não se lê como código até um retorno fica de fora. Nos três discos ela acha exatamente o que estava escrito à mão: as 7 funções do `gaze69.cfg` (o comando antigo `missing` achava 4), as 5 do `GH4E69` mais uma, e uma no `GHSE69`.
- **Registradores que guardam valor global.** A EABI manda a função salvar `r14`–`r31` antes de usar, e a tradução conta com isso: esses registradores não passam pelo contexto nas chamadas. Um jogo compilado com um deles reservado lê o registrador sem nunca tê-lo salvo. A análise conta, por registrador, as funções que o leem sem valor próprio e as que o salvam: em todo jogo há duas ou três (código de partida, troca de contexto) e umas vinte para o `r31`, contra milhares que salvam; no `GH4E69` o `r14` tem 38 leitoras contra 88 que salvam. Passa por global o registrador com 16 leitoras ou mais e pelo menos um oitavo das que salvam. Esse registrador então passa pelo contexto em toda chamada e retorno, como o `r2` e o `r13` (`Program::shared_gpr`). Para o `GH4E69` isso substitui a tradução exata: para o Switch, 44,9 MB de código em vez de 58,5 MB (no Mac, 18,4 em vez de 24,7), só 32 KB acima da tradução comum, que não roda o jogo.
- **Funções que só aparecem com o jogo rodando.** Se o jogo chama um endereço do executável que a tradução não tem, o runner lê a função direto da memória, anota a linha em `cache/learned.cfg` e recomeça com ela traduzida (no Mac, sozinho; no Switch, a mensagem pede para abrir de novo). O arquivo entra na chave do cache, então a abertura seguinte traduz de novo. Se o que foi aprendido não traduzir, o arquivo é apagado e a tradução segue sem ele. `GCRT_LEARN=0` desliga; `GCBE_ANALYSIS_FUNCTIONS=0` (desenvolvimento) tira as funções da análise para exercitar esse caminho.
- **Altura do quadro.** O renderizador é criado com a altura do EFB antes de o jogo rodar, e nem todo jogo usa 480 linhas (o `GAZE69` usa 448, calculado em tempo de execução: não está nas tabelas de modo de vídeo do executável). O runtime observa as cópias de exibição: 60 seguidas, da linha 0, largura inteira e de outra altura, e o runner anota `efb_height N` em `cache/frame.cfg` e recomeça (no Switch, vale na abertura seguinte). `efb_height = N` no `settings.ini` (ou `GCNX_EFB_HEIGHT`) fixa a altura e desliga a observação.
- **Cópia de tela não suportada.** Uma cópia do EFB para textura num formato que o renderizador não faz encerrava o jogo. No runner genérico ela é deixada de fora (a textura fica com o que tinha) e o log registra cada tipo uma vez, com os registradores: some um efeito, o jogo continua, e o log diz o que falta implementar.
- **16:9 pela câmera do jogo, achada sozinha.** Num port, a câmera larga foi achada à mão (seções acima). No runner genérico, [wide_auto.cpp](../ports/common/wide_auto.cpp) a procura com o jogo rodando: quando há uma vista 3D de formato 4:3 na tela, troca por 16/9 todo float 4/3 da memória do jogo, confere se a projeção que o jogo carrega ficou larga sem perder altura, e devolve a 4/3, por metades, tudo o que a câmera não usa. O que sobra é mantido largo; o renderizador deixa de alargar uma projeção que o jogo já desenhou larga (`set_projection_wide_aspect`, em [gekko-wide-aspect.patch](../tools/patches/gekko-wide-aspect.patch)). Serve à câmera que guarda o formato da vista num float e mantém o ângulo vertical; uma câmera de ângulo horizontal fixo (a do `GAZE69`) perderia altura, e aí a busca desiste e o renderizador continua alargando. A busca não tem como saber se o descarte de objetos do jogo segue o mesmo float: isso se confere olhando. `GCNX_WIDE_CAMERA=1` registra a vista a cada 5 s; `=ab` alterna a cada 2 s entre a câmera do jogo e o renderizador. `wide_camera = 0` no `settings.ini` desliga.
- **Assembly escrito à mão.** A tradução comum trata toda função como código compilado: os registradores que a EABI manda preservar (`r14`–`r31`, `f14`–`f31`) ficam privados de cada função, e de uma chamada só voltam `r3`, `r4`, `f1` e `f2`. Rotinas escritas em assembly não seguem isso, e o resultado é conta errada sem nenhum erro no log: no `GH4E69` eram os vídeos, decodificados em blocos embaralhados. A transformada do decodificador (paired singles) foi cortada em três pela descoberta de funções: a cabeça chama um núcleo posto no meio dela e salta por cima dele para o resto, com os termos em `f8`–`f15` o caminho todo. A análise reconhece três sinais, que código compilado não produz, e marca só essas funções para a tradução exata (`Analysis::exact`):
  - uma chamada ou um desvio de outra função para o meio de uma função (uma sub-rotina local);
  - uma função que usa `r14`–`r31` ou escreve em `f14`–`f31` sem salvá-los, chamada ou alcançada por desvio de outra função (pedaços de uma mesma rotina). Ficam de fora os registradores globais, as rotinas de salvar e restaurar registradores e as que carregam um contexto inteiro;
  - uma função que lê `r0`, `r5`–`r12`, `f0` ou `f3`–`f13` logo depois de uma chamada, antes de escrever neles, quando a função chamada é uma folha sem quadro de pilha que escreve naquele registrador (ela devolve um valor ali). As duas condições existem por causa do GCC, que copia metades nunca escritas de um valor de 64 bits (`mr r10,r9` depois de uma chamada, ao converter inteiro em double): uma cópia simples não conta, e sem as condições 55 das 61 funções marcadas no `GH4E69` eram código compilado comum. Ler depois da chamada um registrador que a folha não toca funciona na tradução comum e não marca nada.

  As entradas dos dois primeiros casos também ficam "abertas" (`Analysis::open`, `Program::open`): quem as chama recarrega todos os registradores na volta. Uma função exata no meio das comuns guarda a sua própria cópia dos registradores preservados depois de uma chamada (as comuns não os devolvem pelo contexto, e as que salvam um contexto inteiro deixam os delas lá), menos depois de chamar uma entrada aberta e depois de uma instrução que o runtime executa. Nos três discos: `GH4E69` 35 funções exatas e 27 abertas em 20.282; `GAZE69` 49 e 25; `GHSE69` 28 e 10. Fora o decodificador de vídeo do `GH4E69`, é quase tudo código de partida e do depurador do SDK. `gcnx-translate analyze DISCO` lista `exact` e `open`, e com `GCNX_WHY=1` o motivo de cada uma; `GCNX_DUMP=ENDEREÇO:N` mostra as instruções. `GCBE_ANALYSIS_EXACT=0` (desenvolvimento) desliga a frente.
- **Tradução exata.** Continua existindo como último recurso (`--exact`, caixa na janela do app, escolha guardada em `translation.txt`): toda função grava todos os registradores nas chamadas e nos retornos. Nenhum dos três discos precisa dela.

`gcnx-translate analyze DISCO` mostra o que a análise acha sem traduzir, e `translate ... --auto [--learned ARQUIVO]` traduz como o runner genérico (a chave do cache leva uma marca, para uma imagem sem a análise não passar por uma com ela; a marca muda quando a análise muda, porque o código da análise não entra na chave). O app usa `--auto` para todo jogo sem port, mostra o resultado da análise ao abrir o disco e leva o `learned.cfg` do Mac para a pasta do cartão.

**Montar o app.** Depois dos builds do Mac e do Switch (seções acima), mais o runner genérico e o tradutor:

```sh
.tools/python/bin/cmake -S ports/generic -B build/gc-nx -DCMAKE_BUILD_TYPE=Release -DSTARLET_GLES_INCLUDE_DIR="$PWD/.tools/khronos/include" -DSTARLET_GLES_LIBRARY="$PWD/.tools/angle/libGLESv2.dylib" -DSDL2_INCLUDE_DIR="$PWD/.tools/sdl2/include/SDL2" -DSDL2_LIBRARY="$PWD/.tools/sdl2/lib/libSDL2-2.0.dylib"
.tools/python/bin/cmake --build build/gc-nx --target gc-nx gcnx-translate --parallel 8
bash tools/build_switch_port.sh generic
bash tools/recomp-app/build.sh        # build/recomp-app/GC Recomp NX.app e o LEIA-ME.txt ao lado
```

**Cópia para publicar.** `APP_PUBLIC=1 bash tools/recomp-app/build.sh` monta em `build/recomp-app-public/` o app que vai para Releases e o `GC-Recomp-NX-mac-arm64.zip` (o app, o `LEIA-ME.txt` e o `LICENCAS.txt`). [public.py](../tools/recomp-app/public.py) faz duas coisas na cópia antes da assinatura: regrava a seção de dados dos NROs dos ports sem a capa (o programa não é tocado) e troca, no mesmo tamanho, as cadeias que nomeiam pastas da máquina dentro dos programas (o caminho padrão da configuração nos runners dos ports, que o app nunca usa porque passa a configuração por variável de ambiente, e três `__FILE__` da SDL2). Ele para com erro se a pasta pessoal ou o nome do usuário de quem monta ainda aparecerem. Os textos de licença disponíveis no ambiente vão em `Contents/Resources/licenses/`. O app é assinado *ad hoc*: quem baixa precisa tirar a quarentena (`xattr -dr com.apple.quarantine`), como diz o README.

O script copia para dentro do app o que já foi compilado; um runner que falte fica de fora e o app avisa ao abrir o jogo dele. As peças do NSP entram se o SDK do Switch, o nx-hbloader e as ferramentas de `.tools/bin` estiverem lá; sem elas o app sai sem essa opção. Do jogo, o app só leva o que os NROs dos ports já trazem (a capa embutida); disco, pacote de texturas e chaves ficam de fora.

**Testar sem a janela.** O executável do app aceita os mesmos passos pela linha de comando:

```sh
APP="build/recomp-app/GC Recomp NX.app/Contents/MacOS/GCRecompNX"
"$APP" --info jogo.iso                      # ID, revisão e o runner escolhido
"$APP" --recompile jogo.iso                 # a tradução para o Switch
"$APP" --package jogo.iso DESTINO [--no-disc] [--keys prod.keys] [--cover capa.jpg] [--send [--install]]
"$APP" --play jogo.iso [--record-textures] --seconds 60 --capture DIR
"$APP" --textures jogo.iso [--import textures.dump]   # monta o textures.hdpack com as gravações do jogo
"$APP" --snapshot janela.png [jogo.iso]     # a janela desenhada num PNG
```

Todos aceitam um `.zip` ou `.7z` no lugar da imagem. `GCNX_GENERIC=1` no ambiente dá o runner genérico a qualquer disco.

**Limites.** A análise só vê o executável principal: código que o jogo monta ou carrega por conta própria fora dos módulos REL não é traduzido. A câmera larga automática não serve a um jogo de ângulo horizontal fixo (o `GAZE69`; o port dele tem a câmera feita à mão). O que ainda faltar aparece no registro, e entra à mão no `game.cfg` ou vira um port. Texturas ampliadas continuam a ser feitas com [tools/hd-textures](../tools/hd-textures); o app só leva junto o pacote pronto. No Mac os gráficos continuam desenhados na CPU, então a velocidade ali não é a do Switch.

### Jogos que dão filas próprias ao processador gráfico

O `GH4E69` grava os comandos de cada quadro num buffer seu e depois manda o processador gráfico ler esse buffer (`GXSetGPFifo` com uma fila que não é a da CPU), enquanto já grava o quadro seguinte em outro. O runtime só desenhava o que a CPU escrevia na fila ligada, então o jogo esperava um desenho que nunca vinha e avançava por tempo esgotado: um quadro a cada 44 campos. [gekko-gp-fifo.patch](../tools/patches/gekko-gp-fifo.patch) trata disso em três partes, todas inertes num jogo que não usa filas próprias:

- **Leitura da fila.** Com a leitura ligada e a ligação desligada, os comandos entre os ponteiros de leitura e de escrita vão ao renderizador, como o processador do console os leria (`GCRT_GP_UNLINKED=0` desliga, `GCRT_GP_UNLINKED_LOG=1` registra cada leitura).
- **O relógio do jogo espera o desenho.** Esse tipo de jogo desenha por referência o que deixou nos buffers e os regrava quando o processador gráfico termina; se o aviso demora mais de alguns campos, ele desiste e regrava assim mesmo. No console isso não acontece; aqui, atrás de uma tarefa longa do renderizador (as texturas de uma cena), acontecia. Agora um campo não começa enquanto a thread de GX esteve ocupada durante todo o campo anterior (`GCRT_GX_RETRACE_WAIT=0` desliga).
- **Lista regravada não derruba o jogo.** Se mesmo assim uma lista chamada já não for uma lista, a chamada é pulada e o fluxo segue depois dela. O log conta os dois casos na linha `gp:`.

O mesmo jogo pede uma cópia do EFB que o renderizador não fazia: para IA8 com a conversão para intensidade (o brilho da cena, ao entrar na fase). [gekko-ia8-intensity-copy.patch](../tools/patches/gekko-ia8-intensity-copy.patch) a acrescenta aos três caminhos da cópia (codificação na CPU, decodificação e shader) e ao teste `texture_copy_resident`; a exceção de cópia não suportada passou a listar os registradores, que é o que diz qual caso falta.

Estado do `GH4E69` no Mac com isso: dos avisos legais até dentro da primeira fase, em 16:9 pela câmera do jogo. No Switch ainda não foi aberto.

## Switch Transfer (Mac ↔ Switch pelo USB)

[tools/switch-transfer](../tools/switch-transfer) é um app nativo do Mac (SwiftUI) que fala MTP direto pelo framework `IOUSBHost`, sem bibliotecas externas, com o DBI do Switch em "Run MTP responder". Ele tem duas abas:

- **Cartão SD:** os armazenamentos do Switch ("1: SD Card", "7: Saves" etc.), com navegação por pastas. Arquivos e pastas arrastados do Finder vão para a pasta aberta, com substituição de nomes iguais depois de confirmação. Há também Enviar…, Baixar…, Nova pasta, Renomear e Apagar (com confirmação; não há lixeira no cartão).
- **Instalar jogos:** uma fila de `.nsp`, `.nsz`, `.xci` e `.xcz` enviada ao armazenamento "SD Card install" (ou "NAND install") do DBI, que instala cada arquivo ao recebê-lo, com progresso por arquivo.

O menu Azkaban NX envia o pacote para `sdmc:/switch/azkaban-nx`. O botão Conectar encerra o `ptpcamerad` (Captura de Imagem), que o macOS reinicia e que prende todo aparelho MTP, e abre a interface antes dele. O ícone é o do disco externo USB do próprio macOS, copiado no build e fora do repositório.

```sh
bash tools/switch-transfer/build.sh
```

O app fica em `build/switch-transfer/` e uma cópia em `Azkaban NX/`. A leitura foi testada com o DBI do usuário (8 armazenamentos e a raiz do cartão). Envio, download, renomear, apagar e instalação ainda não foram testados no console.

Para um port qualquer há o `nx-port`, de linha de comando, com a pasta do port em `sdmc:/switch/` como parâmetro:

```sh
bash tools/switch-transfer/debug/build_port.sh
build/switch-debug/nx-port ls chamber-nx
build/switch-debug/nx-port put chamber-nx build/ghse69/card-back ARQUIVO...
build/switch-debug/nx-port log chamber-nx build/ghse69/card-log
build/switch-debug/nx-port install ARQUIVO.nsp
build/switch-debug/nx-port installed chamber
```

`ls` mostra o espaço livre e a pasta; `put` cria a pasta quando falta, envia cada arquivo (substitui nomes iguais) e baixa de volta para conferir o SHA-256; `log` baixa os `.txt` da pasta e os dois relatórios de erro mais novos do Atmosphere. `install` envia um NSP ao "SD Card install" do DBI, que o instala, e `installed` lista as entradas de "Installed games" que contêm o texto. O envio, a volta e a instalação foram testados no console com o pacote do `GHSE69`.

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
git -C .tools/gekko-experiment apply "$PWD/tools/patches/gekko-ghse69-gather-reset.patch"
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
