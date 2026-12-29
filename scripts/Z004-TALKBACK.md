# Harness manual Z004 para inspeção TalkBack

O harness é opt-in e não integra o executor CI. Só deve ser usado depois da revisão QA e coordenação PM/operador; não execute AVD visível nem habilite áudio antes disso. Ele inicia AVD próprio, servidor ADB privado, instala o APK debug do Zelo e abre Ajustes de acessibilidade. **Instala o APK do Zelo no guest; não instala TalkBack**. O operador pode habilitar somente um serviço TalkBack já presente no guest. Não há download.

As verificações de propriedade cobrem o PID/start time e grupo do servidor ADB, o launcher do emulador e os processos QEMU descendentes, os sockets de console `port` e transporte `port+1`, a conexão TCP do ADB privado ao transporte, o nome/serial do AVD e o marcador privado. A espera de listeners é limitada. Antes de cada comando de guest, as verificações são repetidas; antes de sinalizar/remover, a identidade é revalidada. Qualquer dúvida preserva recursos em vez de os sinalizar/remover.

Isso reduz riscos, mas **não elimina TOCTOU**: o sistema pode mudar processos/sockets entre a última observação e o comando subsequente. A prova é local ao host/ADB e não é uma garantia contra corrida ou agente host deliberadamente malicioso. A validação de processos descendentes pode não cobrir todos os layouts de launcher/QEMU de cada versão do SDK; nesse caso o harness falha fechado, e não deve ser enfraquecido para “fazer funcionar”.

O diretório privado é criado com `umask 077` e modo 0700. O harness não grava saída bruta de ADB/emulador, dumps de hierarquia, screenshot, logs de instalação, texto livre, hostname, tokens ou chaves. Só mantém um resultado booleano de confirmação quando a sessão conclui; em falha de prova de posse preserva o diretório privado para diagnóstico. O resultado de áudio depende da audição humana e não é prova automatizada de fala.

Validação sem AVD real:

```sh
bash -n scripts/z004-talkback-inspect.sh scripts/test-z004-talkback-inspect.sh
scripts/test-z004-talkback-inspect.sh
```
