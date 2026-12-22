# gc-recomp-nx

Recompilação estática de jogos de GameCube (PowerPC) para ARM64, com saída para Nintendo Switch. As ferramentas rodam num Mac com Apple Silicon, onde o mesmo jogo traduzido também abre numa janela para teste.

O projeto é uma camada sobre o [gekko-recomp](https://github.com/Producdevity/gekko-recomp) e o [Starlet](https://github.com/Producdevity/starlet): o gekko-recomp traduz o código PowerPC do disco e substitui o hardware do GameCube, e o Starlet decodifica os comandos gráficos GX e os desenha com OpenGL ES. O gc-recomp-nx acrescenta o que falta para rodar no Switch (Horizon, libnx) e as ferramentas de build, empacotamento e depuração.

## Estado

- **Jogos:** um, *Harry Potter and the Prisoner of Azkaban* (`GAZE69`, EUA, revisão 0). O port se chama Azkaban NX e fica em [ports/gaze69](ports/gaze69).
- **Switch 1 (Atmosphère):** o jogo roda do menu ao gameplay. No último teste medido no console (17 minutos de jogo) a mediana foi de 29,4 quadros/s, com 25–28 nas cenas com mais de 1.000 draws por quadro. O jogo original roda a 30.
- **Mac Apple Silicon:** o jogo roda em janela ou tela cheia, mas os gráficos são desenhados na CPU (ANGLE sobre SwiftShader), o que limita a cena 3D a 17–27 quadros/s.
- **Generalização:** os scripts e a camada do Switch ainda levam o nome e a configuração desse jogo. O [roadmap](ROADMAP.md) lista os passos para aceitar outros.

O histórico de cada build e de cada teste no console está em [docs/PROGRESS.md](docs/PROGRESS.md).

## O que o programa gera

| Saída | Onde fica | Para que serve |
|---|---|---|
| NRO | `build/switch-sd/switch/azkaban-nx/azkaban-nx.nro` | O jogo como homebrew, aberto pelo Homebrew Menu |
| Pasta `switch/` | `build/switch-package/switch/` | Vai para a raiz do cartão SD: NRO, configuração do jogo e `controls.ini` |
| NSP *forwarder* | `build/switch-package/*.nsp` | Título instalável que aparece no menu do Switch e abre o NRO |

Nenhuma saída contém código ou dados do jogo. O NRO traduz o código PowerPC na primeira abertura, a partir da imagem do disco que você coloca ao lado dele no cartão, e guarda a tradução em `cache/`.

## O que você precisa trazer

- A imagem do disco do seu jogo (`.rvz`, `.iso` ou `.gcm`).
- Para o NSP, o `prod.keys` do seu próprio console.
- Um Switch com Atmosphère: o código traduzido usa a memória JIT da libnx.

O repositório não inclui nem distribui discos, chaves, ferramentas de terceiros ou binários gerados.

## Como usar

Requisitos no Mac: Xcode com as ferramentas de linha de comando, Git, Python 3.11 ou posterior e acesso à rede no primeiro preparo.

```sh
bash tools/setup.sh switch
bash tools/build_switch_gaze69.sh
GAZE69_KEYS=caminho/do/prod.keys GAZE69_DISC="caminho/do/jogo.rvz" bash tools/build_switch_nsp.sh
```

O primeiro comando prepara o compilador (pacote Zig), o sysroot do devkitPro e as ferramentas do NRO em `.tools/`. O segundo compila o NRO e monta a pasta do cartão. O terceiro gera o NSP e o pacote final em `build/switch-package/`.

O preparo ainda tem passos manuais: o checkout do gekko-recomp na revisão fixada com o [patch](tools/patches/gekko-gaze69-host-experiment.patch) aplicado, a ANGLE e o SDL2 para o Mac, e o nx-hbloader e o hacBrewPack para o NSP. Os comandos e as revisões estão em [docs/LABORATORIO.md](docs/LABORATORIO.md).

Para rodar no Mac, depois do build descrito no mesmo documento:

```sh
GAZE69_DISC="caminho/do/jogo.rvz" bash tools/run_gaze69.sh --windowed
```

## Como é feito

- **Tradução:** gekko-recomp `d9e63cca2619129923ce924ae2c09bbf01cb3bf2` e Starlet `417a87a0c5a88b965336909499f6adc8f0f5bf78`, com as mudanças deste projeto num [patch](tools/patches/gekko-gaze69-host-experiment.patch) sobre essas revisões. O código do jogo não é alterado.
- **Camada do Switch** ([ports/gaze69/switch](ports/gaze69/switch)): memória do jogo e código traduzido no Horizon, threads posicionadas por núcleo (jogo, GX e GL), alocador por thread, shaders compilados antes do jogo e um amostrador que grava no log onde cada thread gasta tempo.
- **Controles:** `controls.ini` no cartão; por padrão os botões ficam nas posições do controle do GameCube.
- **Switch Transfer** ([tools/switch-transfer](tools/switch-transfer)): app do Mac que fala MTP com o DBI do Switch para enviar arquivos, baixar o log e instalar o NSP.
- **Testes:** os testes do Starlet e do gekko-recomp, a verificação do NRO (`tools/verify_switch.py`) e roteiros automáticos de jogo no Mac (`tools/playtest_input.py`).

## Créditos e licença

O gc-recomp-nx é distribuído sob a [GNU GPL v3](LICENSE), a mesma licença do gekko-recomp e do Starlet, de [Producdevity](https://github.com/Producdevity), dos quais ele deriva. Também usa libnx e o sysroot do devkitPro, nx-hbloader e switch-tools (switchbrew), hacBrewPack, ANGLE, SDL2 e zstd, cada um sob a sua licença e fora deste repositório.

Este projeto não é afiliado à Nintendo nem aos donos dos jogos. Os nomes dos jogos pertencem aos seus titulares e aparecem aqui só para identificar a compatibilidade.
