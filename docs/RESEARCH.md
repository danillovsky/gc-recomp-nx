# Relatório de viabilidade

## Resultado

A cadeia PowerPC → C → ARM64 funciona para uma amostra original. O usuário confirmou a execução do primeiro NRO no Switch. A segunda versão traduz nove instruções, passou em nove casos no Mac e foi empacotada em um novo NRO. O teste físico da segunda versão está pendente.

## Identificação do disco

| Campo | Observado |
| --- | --- |
| Imagem | NKit ISO, assinatura `NKIT v01` |
| Cabeçalho | Assinatura GameCube `c2339f3d`, título interno `Harry Potter : POA` |
| Game ID e região | `GAZE69`, EUA |
| Disco e revisão | Disco 1, índice 0, revisão 0 |
| Tamanho e SHA-256 da imagem NKit | 1.348.405.248 bytes · `efce3010b6422fbd4a1c7a1752725e3edd6270f53853991cb103499466314ef4` |

Os hashes foram calculados a partir dos bytes fornecidos, com leitura em fluxo da imagem. O hash identifica a representação NKit. A inspeção abrangeu formato, identificação e checksums. Engine, bibliotecas e comportamento do executável do jogo ficam sem diagnóstico. [Formato do cabeçalho GameCube](https://nakardo.github.io/emu-docs/GameCube/General/yagcd.pdf#page=190)

## Estratégias comparadas

| Estratégia | Evidência e implicação para a amostra |
| --- | --- |
| DolRecomp → C → compilador ARM64 | O backend C compilou no Apple Silicon e passou nos 20 testes upstream. A saída C da amostra compila com Apple Clang para Mach-O e para ELF AArch64. A prova de conceito adota essa rota. |
| DolRecomp → LLVM | O backend é mantido no mesmo projeto e depende de LLVM 19 ou 20. O experimento selecionou o backend C, que tem menos dependências de build. |
| gekko-recomp → AArch64 | O backend `gcbe` emitiu e executou AArch64 nas amostras upstream. O build sem frontend passou nos 15 testes em Apple Silicon. O frontend documentado usa Linux, SDL2 e OpenGL ES via Starlet. O suporte de sistema e de GPU no Switch fica em aberto. |
| RecompCore + Dolphin | Um núcleo recompilado dentro do Dolphin usa fallback do interpretador. É uma referência para comparação em desktop. |
| gcrecomp e GameCubeRecompiled | Respectivamente, C com runtime cuja documentação prioriza Windows/D3D11 e um experimento de emissão em Rust. A compatibilidade de runtime com Switch fica em aberto. |

HPCOS-GC-RECOMP documenta um pipeline desktop para o Game ID `GHSE69` e usa DolRecomp e ModernGekko. Seus resultados se aplicam àquele alvo. A matriz de projetos, licenças e atividade está em [Referências](REFERENCES.md).

## Limites da evidência

A amostra exercita multiplicação e adição de 32 bits, truncamento, retorno por LR, leitura e escrita big-endian em um buffer e um desvio condicional. A evidência de memória cobre os casos testados em RAM. Exceções, renderização GX, desempenho, áudio e armazenamento exigem testes próprios. A validação do NRO no Mac confirma o formato e as seções carregáveis.
