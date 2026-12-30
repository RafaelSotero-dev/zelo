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

O job Android publica somente um resumo sanitizado por API: resultados distintos
de compilação, unitários, lint, assemble, instalação Maestro, executor Android,
instrumentados e Maestro; JUnit fornece testes/falhas/skips e lint fornece
erros/avisos. XML ausente/inválido, teste zero ou qualquer falha/skip reportado
é marcado BLOCKED; os nomes, mensagens e dados XML não são copiados. Nenhum
log de runner, Gradle, emulador, ADB ou Maestro nem relatório bruto é anexado
como artifact. Erros de etapa são mensagens fixas; diagnósticos detalhados
ficam apenas no runner efêmero.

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

Em `cli-2.14.0`, a inspeção anterior de bytecode com `javap` observou a leitura
de `MAESTRO_CLI_NO_ANALYTICS` e um desvio de dispatch. Isso é evidência parcial,
não comprova desativação integral de toda telemetria, inclusive em `--version`.
Por isso o workflow atual **não baixa nem executa Maestro**, nem mesmo
`--version`: o step `maestro-install` falha explicitamente com motivo fixo,
instrumentados podem prosseguir sem Maestro, e o resumo final permanece
BLOCKED. Nenhuma variável de opt-out é tratada como prova suficiente. Só
reconsiderar após prova verificável/decisão documentada que cubra todos os
caminhos de telemetria; jamais ativar telemetria.

`scripts/run-maestro-smoke.sh` também tem guarda operacional que exige
`GITHUB_ACTIONS=true` antes de qualquer instalação/execução, para falhar fechado
fora do CI esperado. Essa variável não é uma fronteira de segurança: qualquer
processo local pode defini-la manualmente. Ela previne execução acidental, não
substitui o bloqueio de política acima, isolamento nem aprovação. O teste usa
stubs e comprova que, sem a variável, o helper falha antes de chamar ADB/Maestro;
Maestro não é executado localmente.

Antes de abrir OpenCode na worktree, executar `npm ci --ignore-scripts
--no-audit --no-fund`. O OpenCode configura `mcp.servers.mobile-next` como
servidor local instalado a partir de `package-lock.json`, com a árvore transitiva e
integrities versionadas, mas o mantém desabilitado até provar isolamento ADB
privado. A versão direta é `@mobilenext/mobile-mcp@1.0.25`;
o npm publica
`sha512-/qLdxapTDDpuQ9em4xrdkXGyAXlSHd1B9dvfKqtgQ5FcsBMxryzUFhqCXwCblW2Hdw/lSBqJM5LOSty2WBhj8g==`.
Inspecionei o código lockfile-pinado: `server.js` retorna de `posthog()` quando
`MOBILEMCP_DISABLE_TELEMETRY` é truthy; a config passa `"1"` e `DO_NOT_TRACK=1`.
A dependência Node `mobilewright` também contém PostHog/Scarf: `telemetry.js`
lê `MOBILEWRIGHT_DISABLE_TELEMETRY` e `scarf()` retorna quando desabilitada; a
config passa `"1"`. `mobile-mcp` inicia mobilecli via `child_process` sem
substituir `env`, que herda o ambiente do servidor. O gate
`scripts/test-mobilemcp-config.sh` verifica versões/config e esses guards.
O código-fonte público do tag mobilecli `1.0.32` (commit
`b1b68e00b5fd2c8730855180a23b6d1d6c3174c5`) não contém referências a
telemetry/PostHog/Scarf, mas não há aqui prova independente de reprodução do
binário npm a partir desse source; não alegar garantia end-to-end para
telemetria interna de binário.
Node `22.15.0` e npm `10.9.2` estão fixados em `.nvmrc`, `package.json`,
`package-lock.json` e CI (`setup-node` pinado); `engine-strict=true` e
`scripts/check-node-toolchain.sh` falham em mismatch. Selecione Node com
`nvm use` ou equivalente e execute o check antes de `npm ci`; CI faz o mesmo.
O MCP usa ADB e pode enxergar/controlar qualquer dispositivo visível ao servidor
ADB a que se conecta; isso não é sandbox. Um boundary descartável sem
passthrough USB continua sendo a opção de isolamento mais forte, mas não é
pré-condição única aprovada para um teste local em host sem aparelhos. A
alternativa local é uma redução de risco operacional, não isolamento absoluto:

1. Antes e durante o ensaio, o operador confirma que dispositivos pessoais USB
   estão desconectados e depuração sem fio desligada. Confirmar primeiro que o
   daemon compartilhado já existe; consultar `adb devices -l` de forma não
   destrutiva antes do setup, antes de iniciar MCP,
   antes de cada interação e ao final; nunca executar `adb kill-server`,
   reiniciar o servidor compartilhado ou autorizar/operar serial inesperado.
   Se qualquer consulta falhar ou listar dispositivo diferente do AVD aprovado,
   parar imediatamente e manter MCP disabled. Consultas periódicas reduzem,
   mas não eliminam corrida TOCTOU: reconexão pode ocorrer entre inspeção e
   ação; se essa possibilidade não puder ser controlada pelo operador, não
   prosseguir.
2. Criar um AVD descartável, sem dados pessoais, e um servidor ADB privado em
   porta/socket dedicado. Não reutilizar o servidor compartilhado. Confirmar
   propriedade do AVD/serial e API; antes de qualquer comando MCP, o ADB privado
   deve listar somente esse AVD e o inventário do host deve continuar sem
   dispositivos reais.
3. Demonstrar o caminho real OpenCode → processo MCP → ADB privado: com a
   configuração ainda inicialmente disabled, habilitar apenas para o ensaio
   aprovado, confirmar que o processo MCP recebe endpoint/ambiente ADB privado,
   e verificar pelo retorno MCP que o serial/API é exatamente o AVD descartável.
   Não basta provar isolamento de porta, existência de um socket privado ou
   testar apenas o CLI ADB.

Neste ambiente a inspeção observou um servidor ADB já existente em
`127.0.0.1:5037`; uma consulta `adb devices -l` retornou lista vazia. Isso é
somente evidência pontual, não controla reconexão nem prova o ADB privado. A
configuração OpenCode permanece `disabled: true`; não foi habilitada nem foi
iniciado AVD/MCP. Portanto o gate de isolamento segue **BLOCKED** até que o
processo real OpenCode→MCP→ADB privado possa ser demonstrado com as verificações
acima, sem exposição a aparelho pessoal.

O cenário é somente smoke de layout: abre a Home preview, confirma título,
faz swipe seguro e confirma emergência. Os controles de destino e emergência
estão desabilitados nesta preview; portanto não prova navegação/ações funcionais.
`scripts/test-maestro-evidence.sh` valida estaticamente o fluxo e a allowlist
de artifacts; `scripts/test-ci-evidence.py` restaura cobertura de unit/lint e
exercita separadamente os reports
instrumentados/Maestro: ausente, XML malformado, zero, falha e skip, além de
estados de etapa não executada. Também testa falha na criação do arquivo de
evidência e executa `publish-ci-evidence.sh` ponta a ponta: resumo válido
BLOCKED é preservado como artifact sanitizado e retorna falha; erro real de
geração remove artifact parcial e também falha; sucesso publica resumo sem
BLOCKED. Confirma ainda que nomes/mensagens sintéticos não vazam. Nenhum
executa Maestro.

Documentação upstream consultada: [Maestro test reports and
artifacts](https://docs.maestro.dev/maestro-flows/workspace-management/test-reports-and-artifacts)
diz que `--format junit --output <arquivo>` gera JUnit XML e que não fica em
`--test-output-dir`/`--debug-output`; confirma o caminho explícito de Maestro
configurado aqui, não seu XML efetivamente produzido. [Gradle JVM test
reports](https://docs.gradle.org/current/userguide/java_testing.html#communicating_test_results_to_ci_servers_and_other_tools_via_xml_files)
documenta JUnit XML por task sob `build/test-results/<task>`, mas não valida
esta combinação Android Gradle Plugin/device instrumentado nem os globs
específicos. O formato/caminhos reais dos XML JUnit do Maestro e Android
continuam sem comprovação de execução. O parser aceita JUnit `testsuite` ou
`testsuites` com atributos padrão, contrato sintético apenas. Verificar
artifacts/caminhos efetivamente produzidos no PR CI real permanece pendente;
reports ausentes/inesperados devem bloquear.

Fluxo obrigatório permanece: compilar Kotlin e AndroidTest, unit tests, lint,
assembleDebug e connectedDebugAndroidTest nas APIs aplicáveis. Falha/ausência
de gate é bloqueante; MCP e Maestro não substituem esses testes.
