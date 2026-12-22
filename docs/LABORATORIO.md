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
