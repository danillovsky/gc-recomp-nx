# Problemas conhecidos

| Item | Estado |
| --- | --- |
| `unzip` rejeita a extensão enganosa do arquivo local | Confirmado que o contêiner é 7z. `bsdtar` leu o cabeçalho e toda a entrada. |
| Servidor de pacotes do devkitPro respondeu HTTP 403 no ambiente | Acesso à camada oficial do Docker Hub funcionou. O bootstrap verifica seu SHA-256 antes de extrair o sysroot e usa ferramentas nativas no macOS. |
| LLD exige um cabeçalho de programa TLS para as relocações da libnx | O build adapta localmente o linker script e usa RELA. O ELF resultante contém somente relocações dinâmicas `R_AARCH64_RELATIVE`. |
| Execução em hardware | O usuário confirmou que o primeiro NRO funcionou. Falta rodar a versão 0.2.0 e conferir os nove casos. |
