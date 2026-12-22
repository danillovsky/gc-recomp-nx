# gc-recomp-nx

<p align="center">
  <a href="https://github.com/danillovsky/gc-recomp-nx/releases/latest/download/GC-Recomp-NX-mac-arm64.zip"><img src="docs/img/instalar-gc-recomp-nx.svg" alt="Instalar o GC Recomp NX: baixar o aplicativo de Mac" width="720"></a>
</p>
<p align="center">O botão baixa o aplicativo. Depois, siga os <a href="#instalar-o-gc-recomp-nx">três passos de instalação</a>.</p>

Recompilação estática de jogos de GameCube (PowerPC) para ARM64, com saída para Nintendo Switch. As ferramentas rodam num Mac com Apple Silicon, onde o mesmo jogo traduzido também abre numa janela para teste.

O projeto é uma camada sobre o [gekko-recomp](https://github.com/Producdevity/gekko-recomp) e o [Starlet](https://github.com/Producdevity/starlet): o gekko-recomp traduz o código PowerPC do disco e substitui o hardware do GameCube, e o Starlet decodifica os comandos gráficos GX e os desenha com OpenGL ES. O gc-recomp-nx acrescenta o que falta para rodar no Switch (Horizon, libnx) e as ferramentas de build, empacotamento e depuração.

## Instalar o GC Recomp NX

O GC Recomp NX é o aplicativo de Mac do projeto: você arrasta a imagem do disco (ou um `.zip`/`.7z` com ela) e ele traduz o código do jogo, monta a pasta do cartão do Switch, gera o NSP, envia tudo pelo USB e abre o jogo no Mac para teste.

**Requisitos:** Mac com Apple Silicon e macOS 13 ou mais novo (o passo de texturas ampliadas pede macOS 26).

1. Baixe [GC-Recomp-NX-mac-arm64.zip](https://github.com/danillovsky/gc-recomp-nx/releases/latest/download/GC-Recomp-NX-mac-arm64.zip) (32 MB) e abra o arquivo: sai a pasta `GC Recomp NX`, com o app, o `LEIA-ME.txt` e o `LICENCAS.txt`.
2. Arraste `GC Recomp NX.app` para a pasta Aplicativos.
3. O app não tem a assinatura paga da Apple, então o macOS recusa a primeira abertura de uma cópia baixada. Libere-o uma vez, no Terminal, e abra:

   ```sh
   xattr -dr com.apple.quarantine "/Applications/GC Recomp NX.app"
   ```

O app baixado não leva disco, capa, chaves nem pacote de texturas: a imagem do disco e o `prod.keys` são os seus. Os programas dos ports vão sem a capa do jogo, e o NSP sai com uma capa desenhada pelo app, que você pode trocar por uma imagem sua. As versões publicadas ficam em [Releases](https://github.com/danillovsky/gc-recomp-nx/releases).

### Montar o app a partir do código

Quem preferir compilar faz o app no próprio Mac. A montagem ainda tem passos manuais de preparo e pede Xcode com as ferramentas de linha de comando, Git, Python 3.11 ou posterior e acesso à rede no primeiro preparo.

1. Baixe o código e prepare o compilador e as ferramentas do Switch em `.tools/`:

   ```sh
   git clone https://github.com/danillovsky/gc-recomp-nx.git
   cd gc-recomp-nx
   bash tools/setup.sh switch
   ```

2. Faça o preparo manual descrito em [docs/LABORATORIO.md](docs/LABORATORIO.md): o checkout do gekko-recomp na revisão fixada com os patches de [tools/patches](tools/patches) aplicados na ordem do guia, a ANGLE e o SDL2 para o Mac, e o nx-hbloader e o hacBrewPack para o NSP.

3. Compile o runner genérico e o tradutor (Mac), o runner do Switch e o app:

   ```sh
   .tools/python/bin/cmake -S ports/generic -B build/gc-nx -DCMAKE_BUILD_TYPE=Release -DSTARLET_GLES_INCLUDE_DIR="$PWD/.tools/khronos/include" -DSTARLET_GLES_LIBRARY="$PWD/.tools/angle/libGLESv2.dylib" -DSDL2_INCLUDE_DIR="$PWD/.tools/sdl2/include/SDL2" -DSDL2_LIBRARY="$PWD/.tools/sdl2/lib/libSDL2-2.0.dylib"
   .tools/python/bin/cmake --build build/gc-nx --target gc-nx gcnx-translate --parallel 8
   bash tools/build_switch_port.sh generic
   bash tools/recomp-app/build.sh
   ```

4. Abra `build/recomp-app/GC Recomp NX.app`, ou arraste-o para a pasta Aplicativos. O guia de uso sai ao lado, em `LEIA-ME.txt` ([fonte](tools/recomp-app/LEIA-ME.txt)).

Os runners próprios do Azkaban NX e do Chamber NX entram no app se tiverem sido compilados antes (seções "Execução local no Mac", "Pacote para o Switch 1" e "Segundo port" do guia); sem eles, o app abre esses jogos pelo runner genérico. `APP_PUBLIC=1 bash tools/recomp-app/build.sh` monta a cópia que é publicada: sem capa nos NROs, sem pastas da máquina dentro dos programas e com as licenças das peças que ela carrega.

## Estado

- **Jogos:** dois.
  - *Harry Potter and the Prisoner of Azkaban* (`GAZE69`, EUA, revisão 0): Azkaban NX, em [ports/gaze69](ports/gaze69). É o port medido no console; os números abaixo são dele.
  - *Harry Potter and the Chamber of Secrets* (`GHSE69`, EUA, revisão 0): Chamber NX, em [ports/ghse69](ports/ghse69). Roda no Switch 1 do título ao gameplay, a 40–60 quadros por segundo nas cenas 3D do começo do jogo, com a imagem 16:9 feita pela câmera do próprio jogo.
- **Switch 1 (Atmosphère):** o jogo roda do menu ao gameplay. No último teste medido no console (17 minutos de jogo) a mediana foi de 29,4 quadros/s, com 25–28 nas cenas com mais de 1.000 draws por quadro. O jogo original roda a 30.
- **Mac Apple Silicon:** o jogo roda em janela ou tela cheia, mas os gráficos são desenhados na CPU (ANGLE sobre SwiftShader), o que limita a cena 3D a 17–27 quadros/s.
- **Generalização:** o segundo port usa um runner comum ([ports/common](ports/common)) e scripts que recebem o jogo como parâmetro (`tools/*_port.sh`). O primeiro ainda tem os seus próprios, e a camada do Switch ainda mora na pasta dele. O [roadmap](ROADMAP.md) lista o que falta.
- **Aplicativo de Mac:** o GC Recomp NX recebe a imagem do disco (ou um `.zip`/`.7z` com ela), traduz o código para ARM64 no Mac, monta a pasta do cartão do Switch, gera o NSP com as chaves do console do usuário e envia tudo pelo USB; também abre o jogo no Mac. Um jogo sem port usa o runner genérico ([ports/generic](ports/generic)), ainda experimental, que descobre sozinho o que um port declara à mão (funções fora da descoberta, registradores com valor global, altura do quadro, câmera 16:9) e aprende com o jogo rodando; com ele o `GH4E69` (*Goblet of Fire*) vai até dentro da primeira fase no Mac, e os discos dos dois ports rodam sem nenhum ajuste ([como montar e usar](docs/LABORATORIO.md#aplicativo-de-mac-gc-recomp-nx)). Conferido no Mac; nada do que o app gera foi testado no console ainda.
- **Texturas ampliadas:** o runtime troca as texturas do jogo pelas de um pacote opcional (`textures.hdpack`) feito no Mac a partir das texturas que o seu disco mostra em jogo: ampliação 2x ou 4x por tipo de textura, compressão BC1/BC3, mipmaps e leitura sob demanda. Vale para os dois ports ([como fazer](docs/LABORATORIO.md#texturas-em-alta-resolução)). Conferido no Mac; no console ainda não foi testado.
- **Resolução interna:** o renderizador desenha o quadro em até 3x o tamanho do GameCube e escolhe a escala sozinho enquanto o jogo roda, pelo tempo que os quadros levam; por padrão fica entre 640×480 e 960×720. Inclui filtro anisotrópico. Vale para os dois jogos ([como funciona](docs/LABORATORIO.md#resolução-interna-e-filtro-anisotrópico)). Conferido no Mac; no console ainda não foi testado.

O histórico de cada build e de cada teste no console está em [docs/PROGRESS.md](docs/PROGRESS.md).

## O que o programa gera

| Saída | Onde fica | Para que serve |
|---|---|---|
| NRO | `build/switch-sd/switch/azkaban-nx/azkaban-nx.nro` | O jogo como homebrew, aberto pelo Homebrew Menu |
| Pasta `switch/` | `build/switch-package/switch/` | Vai para a raiz do cartão SD: NRO, configuração do jogo e `controls.ini` |
| NSP *forwarder* | `build/switch-package/*.nsp` | Título instalável que aparece no menu do Switch e abre o NRO |

Esses são os caminhos do Azkaban NX. Os ports feitos com os scripts por jogo usam `build/<id>/`: `build/ghse69/switch-sd/switch/chamber-nx/chamber-nx.nro` e `build/ghse69/switch-package/`.

Nenhuma saída contém código ou dados do jogo. O NRO traduz o código PowerPC na primeira abertura, a partir da imagem do disco que você coloca ao lado dele no cartão, e guarda a tradução em `cache/`. O pacote de texturas é a exceção: ele é feito no seu Mac a partir do seu disco, contém arte do jogo ampliada e, como o disco, fica fora do repositório.

## O que você precisa trazer

- A imagem do disco do seu jogo (`.rvz`, `.iso` ou `.gcm`).
- Para o NSP, o `prod.keys` do seu próprio console.
- Um Switch com Atmosphère: o código traduzido usa a memória JIT da libnx.

O repositório não inclui discos, chaves, capas, pacotes de texturas nem binários. O aplicativo publicado em Releases é o único binário distribuído: leva os programas deste projeto e as ferramentas livres de terceiros de que precisa, com as licenças listadas no `LICENCAS.txt` que o acompanha, e nada de jogo nenhum.

## Como usar

Requisitos no Mac: Xcode com as ferramentas de linha de comando, Git, Python 3.11 ou posterior e acesso à rede no primeiro preparo.

```sh
bash tools/setup.sh switch
bash tools/build_switch_gaze69.sh
GAZE69_KEYS=caminho/do/prod.keys GAZE69_DISC="caminho/do/jogo.rvz" bash tools/build_switch_nsp.sh
```

O primeiro comando prepara o compilador (pacote Zig), o sysroot do devkitPro e as ferramentas do NRO em `.tools/`. O segundo compila o NRO e monta a pasta do cartão. O terceiro gera o NSP e o pacote final em `build/switch-package/`.

Para o Chamber NX (e para qualquer port com `ports/<id>/port.env`), os dois últimos passos recebem o jogo como parâmetro. O NSP precisa de uma capa JPEG de 256×256 em `build/<id>/icon.jpg`:

```sh
bash tools/build_switch_port.sh ghse69
PORT_KEYS=caminho/do/prod.keys PORT_DISC="caminho/do/jogo.iso" bash tools/build_switch_port_nsp.sh ghse69
```

O preparo ainda tem passos manuais: o checkout do gekko-recomp na revisão fixada com os patches de [tools/patches](tools/patches) aplicados na ordem do guia, a ANGLE e o SDL2 para o Mac, e o nx-hbloader e o hacBrewPack para o NSP. Os comandos e as revisões estão em [docs/LABORATORIO.md](docs/LABORATORIO.md).

Para rodar no Mac, depois do build descrito no mesmo documento:

```sh
GAZE69_DISC="caminho/do/jogo.rvz" bash tools/run_gaze69.sh --windowed
PORT_DISC="caminho/do/jogo.iso" bash tools/run_port.sh ghse69 --windowed
```

## Como é feito

- **Tradução:** gekko-recomp `d9e63cca2619129923ce924ae2c09bbf01cb3bf2` e Starlet `417a87a0c5a88b965336909499f6adc8f0f5bf78`, com as mudanças deste projeto em oito patches sobre essas revisões, em [tools/patches](tools/patches): o [principal](tools/patches/gekko-gaze69-host-experiment.patch), o do [gather pipe](tools/patches/gekko-ghse69-gather-reset.patch), que o segundo jogo exigiu, e os das texturas ampliadas, da resolução interna, das filas do processador gráfico, da câmera 16:9, da cópia IA8 e da análise automática. A ordem está no guia do laboratório. O código do jogo não é alterado.
- **Camada do Switch** ([ports/gaze69/switch](ports/gaze69/switch)): memória do jogo e código traduzido no Horizon, threads posicionadas por núcleo (jogo, GX e GL), alocador por thread, shaders compilados antes do jogo e um amostrador que grava no log onde cada thread gasta tempo.
- **Controles:** `controls.ini` no cartão; por padrão os botões ficam nas posições do controle do GameCube.
- **Switch Transfer** ([tools/switch-transfer](tools/switch-transfer)): app do Mac que fala MTP com o DBI do Switch para enviar arquivos, baixar o log e instalar o NSP.
- **Testes:** os testes do Starlet e do gekko-recomp, a verificação do NRO (`tools/verify_switch.py`) e roteiros automáticos de jogo no Mac (`tools/playtest_input.py`).

## Créditos e licença

O gc-recomp-nx é distribuído sob a [GNU GPL v3](LICENSE), a mesma licença do gekko-recomp e do Starlet, de [Producdevity](https://github.com/Producdevity), dos quais ele deriva. Também usa libnx e o sysroot do devkitPro, nx-hbloader e switch-tools (switchbrew), hacBrewPack, ANGLE, SDL2 e zstd, cada um sob a sua licença e fora deste repositório.

Este projeto não é afiliado à Nintendo nem aos donos dos jogos. Os nomes dos jogos pertencem aos seus titulares e aparecem aqui só para identificar a compatibilidade.
