# Pipeline e aceitação da CI

O aceite de PR requer quatro contextos: status `Zelo QA`, job `Zelo bootstrap`,
job `Android gates (API 31)` e job `Android gates (API 35)`. O workflow
`.github/workflows/ci.yml` publica os três jobs; QA publica seu status separado.
A toolchain usa Temurin 17.0.13+11, command-line tools 12266719, Gradle Wrapper 8.9 com checksum,
Android Gradle Plugin 8.7.3, Kotlin 2.0.21, compile SDK 35/build tools 35.0.0
e imagens Google APIs x86_64. O job instala
somente o canal estável e valida as revisões do SDK instaladas (plataformas 31
rev. 1 e 35 rev. 2, emulator 37.3.10, platform-tools 37.0.3, imagens API 31
rev. 14 e API 35 rev. 9). Mudança de revisão estável exige atualização explícita
dos valores e nova validação da matriz.

## Sequência local e pré-PR

QA pode aprovar o pré-PR após revisão local e reprodução dos gates e cenários de
hooks. Após as duas rodadas e o aceite no SHA final publicado, QA usa a skill
`zelo-pr` para abrir ou retomar o PR, verificar os gates, integrar e limpar a
worktree. Qualquer commit posterior invalida a aprovação: QA deve revisar o novo
SHA e repetir os gates antes de prosseguir.

## Habilitação de branch protection

Na consulta remota desta revisão, `main` ainda exigia apenas `Zelo bootstrap` e
`Zelo QA`. O SHA local ainda não foi publicado (GitHub não encontrou check runs
para ele) e a última execução remota examinada só publicou `Zelo bootstrap`;
portanto, os dois contextos Android ainda não apareceram e não foram adicionados.
Depois que o primeiro PR tiver produzido ambos os contextos, PM/CI deve confirmar
permissão e método seguro com o administrador antes de atualizar **somente**
required status checks. Preservar `Zelo bootstrap`, `Zelo QA`, strict/up-to-date
e todas as demais regras. Verificar a regra remota resultante antes de merge.
Não alterar a proteção antes de os contextos existirem e não usar bypass. A
alteração da proteção requer ação/autorização do PM com acesso administrativo.

## Demonstração de bloqueio e recuperação

Ainda não existe evidência remota de PR verde nem de falha bloqueante. Após QA
aprovar o SHA publicado, QA usa a skill `zelo-pr` para abrir/retomar o PR.
Primeiro registrar um run verde dos três
jobs do workflow e confirmar o quarto contexto `Zelo QA` no SHA aprovado. Em
seguida, criar no mesmo PR um commit temporário e controlado que faça somente
`Android gates (API 31)` falhar deliberadamente. Verificar que o check requerido
fica vermelho e que o merge fica bloqueado; não fazer merge. Corrigir/reverter
com um novo commit sem force push. O SHA mudou: QA repete a revisão e os gates e
publica `Zelo QA=success` no novo SHA. CI confirma que o PR voltou a verde nos
quatro contextos, sem conflitos ou pendências, antes de qualquer merge. Não
deixar a task em estado vermelho ou com QA desatualizado.

O job Android publica somente um arquivo de evidência com API e resultados
enumerados de instalação/execução. Nenhum log de runner, Gradle, emulador,
ADB ou Maestro nem relatório bruto é anexado como artifact. Os erros mostram
apenas a etapa que falhou; o diagnóstico detalhado fica restrito ao runner
efêmero durante a execução.

## Prova Z007 de morte de processo/reboot (exceção Z019)

`.github/workflows/z007-reboot-proof.yml` é exclusivamente `workflow_dispatch`,
no default branch, não é check de PR e não altera os quatro contextos acima.
O operador fornece `task/Z007` e SHA completo; o job de autorização aceita
somente esse nome, valida lowercase hex de 40 caracteres, exige que o SHA seja
exatamente o HEAD remoto publicado da branch e descendente do main remoto
atual. O evento deve ter ref `refs/heads/main` e seu `GITHUB_SHA` deve ser o
main consultado. Cada VM revalida HEAD task/main; se main avançar entre jobs,
falha fechada. O segundo job prepara runner GitHub-hosted efêmero, sequencialmente
em API 31/35, com KVM obrigatório.
Actions são pinadas por SHA, permissões são apenas contents:read,
checkout não persiste credenciais, sem secrets ou runner self-hosted.

Z019 valida-se nas duas rodadas e nos quatro checks normais, sem exigir execução
do dispatch antes de merge. QA deve revisar estática e autorizar push de
diagnóstico Z007; o dispatch remoto, após merge Z019, é requisito bloqueante
de Z007. O harness local atual não tem contrato remoto aprovado: o workflow
termina fail-closed com PENDING e não executa esse código. Z007 deverá fornecer
pré-flight no guest que confirme AVD recém-criado e único, ausência de devices
preexistentes e ADB privado antes de qualquer comando destrutivo, sem confiança
em nome/variável de aprovação. Deve gerar somente resumo sanitizado (SHA, API,
run, resultado/skip/timeout/cleanup), nunca logs brutos potencialmente sensíveis.
QA revisa esse contrato e os resultados antes de declarar PASS. Até isso, Z007
é BLOCKED; nenhum artifact de logs é enviado. Qualquer commit invalida prova.
O bootstrap de CI executa `scripts/test-validate-z007-proof.sh` sobre um
repositório temporário sintético: aceita descendente e rejeita SHA ancestral,
divergente, inválido/curto/maiúsculo, HEAD desatualizado, branch/ref erradas e
main divergente. Isso valida somente autorização Git; não demonstra reboot real.
O teste `scripts/test-z007-workflow-trust.sh` aplica allowlist exata das
propriedades top-level, jobs e steps, valores de ações/env/outputs/needs,
working-directory/permissões e fingerprints dos blocos `run`. Rejeita
propriedades inesperadas (`if`, `continue-on-error`, defaults), expressões
secrets/artifacts e checkout/execução do alvo. Também executa os scripts
extraídos em checkout sintético trusted/target e prova que PENDING falha sem
executar o alvo. Isso cobre apenas esta estrutura e estes scripts exatos, não
é detector geral de código malicioso; revisão humana do workflow continua
obrigatória.

## Emulador temporário e limpeza

`scripts/run-android-tests.sh 31|35` é o executor local e do job Android. O
bootstrap executa `scripts/test-run-android-tests.sh`, que usa ferramentas
mockadas para cobrir sucesso, falha Gradle/boot, INT/TERM repetidos durante
teste, processo que ignora TERM, descendente persistente após saída do líder,
falha de cleanup, preservação de exit codes e processo externo intacto. O local
usa `ANDROID_CMDLINE_TOOLS=12.0`; o workflow usa a revisão fornecida pelo
setup-android fixado (12266719), sob `cmdline-tools/latest`. O executor reserva
porta TCP própria do servidor ADB e porta console par do emulador entre
5554–5680 (ADB do emulador na porta seguinte); falha se uma porta estiver
ocupada em vez de conectar ao daemon pré-existente. Ele
inicia ADB `nodaemon` e o emulador em grupos de processo próprios. Gradle/UTP
herda `ANDROID_ADB_SERVER_PORT`, `ADB_SERVER_SOCKET` e `ANDROID_SERIAL`, portanto
usa o servidor privado, sem encerrar nem consultar o ADB padrão. O executor
valida via `ss` que o PID ADB próprio escuta na porta selecionada. A porta desse
servidor é uma porta TCP privada calculada por execução; a porta console do
emulador é par na faixa suportada 5554–5680, com ADB do emulador na seguinte.

Cada invocação cria raiz exclusiva `ZELO_RUN_ROOT` (ou `$TMPDIR/zelo-*`),
com arquivo OWNER e permissões privadas; AVD fica sob essa raiz. EXIT/INT/TERM
termina apenas grupos próprios, tenta TERM e depois KILL com espera limitada,
e remove AVD apenas após validar posse. Logs Gradle, emulator, ADB, avdmanager,
instalação e Maestro permanecem somente na raiz privada do runner durante o
job e não são publicados. Exit code de teste/sinal é preservado; se o teste
passou, falha de cleanup vira erro. SIGKILL/queda não
executam traps: após confirmar que os processos da execução terminaram, confira
o arquivo OWNER e remova somente `$root/avd`; preserve logs e relatórios. Não
apague SDK/cache, AVD externo ou dispositivos. Rodar um AVD de cada vez por
pressão de memória.

O teste `returningFromSystemHomeReopensSamePreview` envia Home ao sistema,
aguarda a Activity sair de STARTED e relança o pacote, então verifica textos
visíveis. Isso demonstra saída via Home e reabertura da Activity por intent; não
testa Zelo como launcher padrão, persistência de perfil nem aceite U1.
# CI e automação de interface

Os gates Android existentes executam em CI em AVDs API 31 e 35; os testes
instrumentados permanecem obrigatórios. O cenário `.maestro/preview-home.yaml`
é uma especificação inicial da Home preview, não substitui testes instrumentados.

O workflow baixa a release oficial `cli-2.14.0` do repositório
`mobile-dev-inc/Maestro` e valida SHA-256
`8ec4d45b57d8fe1cabac5063fba93fe8badd1b0768a01918be2c192b28b96500` antes de
extrair. Executa o cenário somente no AVD isolado já criado pelo runner de
testes, depois dos instrumentados. A CLI é invocada com
`MAESTRO_CLI_NO_ANALYTICS=1`; o workflow confere que essa chave existe no
`Analytics.class` da release baixada antes de executar `--version`. A execução
de teste captura output localmente e não o publica. O instalador não usa
`latest` nem `curl | bash`.

Antes de abrir OpenCode na worktree, executar `npm ci --ignore-scripts
--no-audit --no-fund`. O OpenCode configura `mcp.servers.mobile-next` como
servidor local instalado a partir de `package-lock.json`, com a árvore transitiva e
integrities versionadas, mas o mantém desabilitado até provar isolamento ADB
privado. A versão direta é `@mobilenext/mobile-mcp@1.0.25`;
o npm publica
`sha512-/qLdxapTDDpuQ9em4xrdkXGyAXlSHd1B9dvfKqtgQ5FcsBMxryzUFhqCXwCblW2Hdw/lSBqJM5LOSty2WBhj8g==`.
Inspecionei o código empacotado dessa versão: `server.js` retorna de
`posthog()` quando `MOBILEMCP_DISABLE_TELEMETRY` é truthy; a config passa `"1"`.
O gate `scripts/test-mobilemcp-config.sh` verifica versão/config e esse guard.
O MCP usa ADB, pode enxergar qualquer dispositivo no servidor ao qual conecta,
e a configuração não é sandbox. O isolamento real do MCP permanece BLOCKED:
porta/socket privados não limitam descoberta de dispositivos e `--one-device`
do ADB é documentado para USB, não prova isolamento de emuladores. Desbloquear
somente com um boundary descartável sem passthrough de `/dev/bus/usb` (por
exemplo, VM/container isolado), em que o mesmo boundary inicia um AVD efêmero,
seu ADB privado e o processo MCP, sem socket ADB do host montado. Verificar que
o ADB no boundary lista apenas esse AVD API e que MCP retorna/interage com o
mesmo serial. Sem tal ambiente, manter MCP desabilitado; não usar o servidor
ADB compartilhado.

O cenário é somente smoke de layout: abre a Home preview, confirma título,
faz swipe seguro e confirma emergência. Os controles de destino e emergência
estão desabilitados nesta preview; portanto não prova navegação/ações funcionais.
`scripts/test-maestro-evidence.sh` valida estaticamente o fluxo e a allowlist
de evidência, incluindo entradas negativas, sem executar Maestro.

Fluxo obrigatório permanece: compilar Kotlin e AndroidTest, unit tests, lint,
assembleDebug e connectedDebugAndroidTest nas APIs aplicáveis. Falha/ausência
de gate é bloqueante; MCP e Maestro não substituem esses testes.
