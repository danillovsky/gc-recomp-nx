# Roadmap

## Rumo a uma ferramenta geral

- [x] Um jogo completo no Switch 1: `GAZE69`, do menu ao gameplay, com NRO, pasta `switch/` e NSP *forwarder*.
- [ ] Fechar os 30 quadros/s estáveis nas cenas mais pesadas desse jogo.
- [x] Scripts de build que recebem o jogo como parâmetro (`ports/<id>/port.env` e `tools/<id>.cfg`): `tools/build_switch_port.sh`, `tools/build_switch_port_nsp.sh` e `tools/run_port.sh`.
- [x] Runner comum aos ports (`ports/common`): cada jogo novo só descreve o que é dele.
- [ ] Passar o `GAZE69` para o runner e os scripts comuns e aposentar `tools/*gaze69*` e `tools/build_switch_nsp.sh`.
- [ ] Camada do Switch fora do port: de `ports/gaze69/switch` para uma pasta comum a todos os jogos.
- [x] Um caminho único da imagem do disco à pasta do cartão: o aplicativo de Mac GC Recomp NX (`tools/recomp-app`), que traduz o código no Mac e leva os runners dentro dele.
- [x] Runner genérico (`ports/generic`), para um disco sem port, com a busca das funções que a descoberta deixa de fora e a tradução exata.
- [x] O app aceita `.zip` e `.7z`, gera o NSP (com as chaves do console, lidas no Mac) e envia a pasta e o NSP pelo USB.
- [x] Jogos que apontam o processador gráfico para filas próprias (`gekko-gp-fifo.patch`) e a cópia IA8 com intensidade (`gekko-ia8-intensity-copy.patch`): o `GH4E69` (*Goblet of Fire*) foi de 1,3 quadro/s nos menus até dentro da primeira fase, no Mac, sem port.
- [x] 16:9 pela câmera do jogo achada sozinha no runner genérico (`ports/common/wide_auto.cpp`, `gekko-wide-aspect.patch`); acha a do `GH4E69`.
- [x] Análise automática no runner genérico (`gekko-auto-analysis.patch`): funções fora da descoberta, registradores com valor global (o `GH4E69` deixou a tradução exata: 44,9 MB de código para o Switch em vez de 58,5 MB), funções aprendidas com o jogo rodando, altura do quadro aprendida e cópia de tela não suportada que não derruba o jogo. Contraprova: os discos dos dois ports rodam pelo runner genérico sem nenhum ajuste.
- [x] Assembly escrito à mão no runner genérico: a análise acha as rotinas que passam valores por registradores fora da EABI (sub-rotinas no meio de uma função, pedaços que usam `r14`–`r31` ou `f14`–`f31` sem salvar, folhas que devolvem em registradores voláteis) e traduz só elas no modo exato. Os vídeos do `GH4E69`, que saíam embaralhados, ficaram corretos no Mac.
- [x] Busca automática da câmera nos discos dos dois ports, como contraprova: acha a do `GHSE69` (dois floats) e desiste, como esperado, na do `GAZE69` (ângulo horizontal fixo).
- [x] Texturas ampliadas dentro do app: gravar ao jogar no Mac, buscar a gravação do cartão, ampliar e montar o `textures.hdpack`, que entra na pasta do Switch.
- [ ] Testar no Switch 1 o que o app gera: a pasta, o NSP, o envio pelo USB, o código traduzido no Mac e o runner genérico com o `GH4E69` (velocidade, e o recomeço depois de aprender uma função ou a altura do quadro, que no console pede abrir o jogo de novo).
- [ ] App: confirmar a instalação do NSP pelos NCAs na área `registered` do cartão; a lista "Installed games" do DBI só é montada ao abrir o MTP e nunca mostra o título recém-instalado.
- [ ] Câmera larga automática para jogos de ângulo horizontal fixo (o caso do `GAZE69`, hoje feito à mão no port).
- [ ] Rodar o runner genérico num jogo de outro motor e de outra editora: os três discos de prova são da mesma família.
- [ ] `GH4E69`: jogar além do acampamento, conferir som e save.
- [ ] `GH4E69`: parada intermitente da imagem depois de "Press START" no Mac (1 em 8 execuções em 22/12/2026, saída 0, sem erro); amostrar o processo parado e ver se também acontece sem as funções exatas da análise.
- [ ] NSP e envio ao console dentro do app.
- [ ] Preparo automático das ferramentas que hoje são manuais (gekko-recomp com o patch, ANGLE, SDL2, nx-hbloader, hacBrewPack).
- [x] Segundo jogo, para separar o que é do port do que é do programa: `GHSE69`, do título ao gameplay no Mac, com NRO e NSP gerados.
- [x] Testar o `GHSE69` no Switch 1 e medir os quadros por segundo: 40 a 60 quadros por segundo nas cenas 3D do começo do jogo.
- [x] Câmera 16:9 feita pelo próprio jogo no `GHSE69`, como no `GAZE69`.
- [ ] Conferir no Switch a câmera 16:9 do `GHSE69` (objetos nas laterais) em mais cenários.
- [x] Texturas ampliadas num pacote opcional, com uma solução só para todos os ports (`starlet::gx::hd` + `tools/hd-textures`).
- [ ] Testar os pacotes de texturas no Switch 1: suporte a BC1/BC3 no driver, memória, leitura do cartão e quadros por segundo.
- [ ] Cobrir mais áreas dos dois jogos nos pacotes, com despejos feitos em jogo (`texture_dump = 1`).
- [x] Resolução interna acima da do GameCube (até 3x), com ajuste automático pela duração dos quadros, e filtro anisotrópico (`gekko-render-scale.patch`); conferido no Mac.
- [ ] Testar a resolução interna no Switch 1: folga da GPU, comportamento do ajuste automático, custo do filtro anisotrópico e dos caminhos de cópia do EFB com a escala ligada.
- [ ] Propor ao gekko-recomp e ao Starlet as correções que não dependem do Switch.

## Laboratório

### Viabilidade

- [x] Identificar a imagem local pelo cabeçalho e calcular os hashes em fluxo.
- [x] Avaliar as referências e documentar a escolha do compilador e do backend de geração.
- [x] Compilar o DolRecomp no macOS ARM64 e rodar os testes upstream.

### Ambiente e prova de conceito

- [x] Configurar o Git local e automatizar o preparo de ferramentas sob `.tools/`.
- [x] Gerar a amostra PowerPC, recompilar para C e executar os resultados no macOS ARM64.
- [x] Compilar e empacotar a amostra em NRO e verificar o pacote.
- [x] Rodar o NRO inicial de seis casos no Switch 1. Execução confirmada pelo usuário.
- [x] Ampliar a amostra com leitura e escrita big-endian e um desvio condicional. Validar os nove casos no Mac e verificar o NRO 0.2.0.
- [ ] Rodar o NRO 0.2.0 no Switch 1 e confirmar a saída de nove casos e o retorno com **+**.
