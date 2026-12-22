# Roadmap

## Rumo a uma ferramenta geral

- [x] Um jogo completo no Switch 1: `GAZE69`, do menu ao gameplay, com NRO, pasta `switch/` e NSP *forwarder*.
- [ ] Fechar os 30 quadros/s estáveis nas cenas mais pesadas desse jogo.
- [x] Scripts de build que recebem o jogo como parâmetro (`ports/<id>/port.env` e `tools/<id>.cfg`): `tools/build_switch_port.sh`, `tools/build_switch_port_nsp.sh` e `tools/run_port.sh`.
- [x] Runner comum aos ports (`ports/common`): cada jogo novo só descreve o que é dele.
- [ ] Passar o `GAZE69` para o runner e os scripts comuns e aposentar `tools/*gaze69*` e `tools/build_switch_nsp.sh`.
- [ ] Camada do Switch fora do port: de `ports/gaze69/switch` para uma pasta comum a todos os jogos.
- [ ] Um comando único que leva da imagem do disco ao pacote do cartão.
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
