# Roadmap

## Rumo a uma ferramenta geral

- [x] Um jogo completo no Switch 1: `GAZE69`, do menu ao gameplay, com NRO, pasta `switch/` e NSP *forwarder*.
- [ ] Fechar os 30 quadros/s estáveis nas cenas mais pesadas desse jogo.
- [ ] Scripts de build que recebem o jogo como parâmetro (`ports/<id>` e `tools/<id>.cfg`), sem `gaze69` no nome.
- [ ] Camada do Switch fora do port: de `ports/gaze69/switch` para uma pasta comum a todos os jogos.
- [ ] Um comando único que leva da imagem do disco ao pacote do cartão.
- [ ] Preparo automático das ferramentas que hoje são manuais (gekko-recomp com o patch, ANGLE, SDL2, nx-hbloader, hacBrewPack).
- [ ] Segundo jogo, para separar o que é do port do que é do programa.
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
