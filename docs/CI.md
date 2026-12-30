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

## Revisão e CI remota

A revisão local do QA limita-se a diff, código e aceite da task. Não executar
builds, testes, linters, scripts de verificação, MCP, Maestro ou emuladores na
máquina local. O GitHub Actions executa os checks automatizados nas APIs 31/35;
falha ou ausência de check é bloqueante. Após a análise, QA abre/retoma o PR e
só integra com todos os checks remotos obrigatórios verdes, conforme
`zelo-pr`. Qualquer commit ou mudança de base exige nova análise e CI remota.

**Transição ainda bloqueada:** a política atualmente integrada exige duas
rodadas locais e status QA publicado antes do PR, em conflito com o fluxo acima.
Esta edição não revoga a regra integrada nem muda os pré-requisitos da skill;
PM deve decidir a transição antes de qualquer afirmação de conformidade ou PASS.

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
com um novo commit sem force push. O SHA mudou: QA repete a análise de código e
a CI remota repete os gates. O status QA no novo SHA continua sujeito à decisão
de transição descrita acima. CI confirma que o PR voltou a verde nos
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

`scripts/run-android-tests.sh 31|35` é usado somente pelo job Android no GitHub. O
bootstrap remoto executa `scripts/test-run-android-tests.sh`, que usa ferramentas
mockadas para cobrir sucesso, falha Gradle/boot, INT/TERM repetidos durante
teste, processo que ignora TERM, descendente persistente após saída do líder,
falha de cleanup, preservação de exit codes e processo externo intacto. O job
usa a revisão fornecida pelo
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
## CI e automação de interface

Os gates Android existentes executam em CI em AVDs API 31 e 35; os testes
instrumentados permanecem obrigatórios. O cenário `.maestro/preview-home.yaml`
é uma especificação inicial da Home preview, não substitui testes instrumentados.

O workflow baixa exclusivamente Maestro `cli-2.14.0` e valida o SHA-256 do ZIP
antes de extrair. O fornecedor documenta `MAESTRO_CLI_NO_ANALYTICS` como
desativação da coleta de analytics e mostra seu uso antes de executar comandos:
[referência oficial de variáveis](https://docs.maestro.dev/maestro-cli/environment-variables.md).
O release oficial é a tag `cli-2.14.0`, commit
[`7c7f4bc`](https://github.com/mobile-dev-inc/Maestro/releases/tag/cli-2.14.0).
`scripts/verify-maestro-analytics.sh` inspeciona o bytecode do JAR já baixado:
o getter lê a variável, e o predicado do dispatcher rejeita evento quando ela
está presente, inclusive se o estado salvo estiver habilitado. O job passa
`MAESTRO_CLI_NO_ANALYTICS=true` tanto a `--version` quanto ao smoke; também
desabilita a notificação de AI e a checagem de update. Esta evidência confirma o
opt-out suportado e o gate do dispatcher nessa versão, sem alegar ausência
absoluta de todo tráfego de rede. Maestro roda somente em GitHub Actions nos
jobs API 31/35; nunca localmente.

`scripts/run-maestro-smoke.sh` também tem guarda operacional que exige
`GITHUB_ACTIONS=true` antes de qualquer instalação/execução, para falhar fechado
fora do CI esperado. Essa variável não é uma fronteira de segurança: qualquer
processo local pode defini-la manualmente. Ela previne execução acidental, mas
não é controle de segurança nem substitui a política de executar o fluxo apenas
no GitHub Actions. O teste usa stubs e comprova que, sem a variável, o helper
falha antes de chamar ADB/Maestro; o teste do helper não executa Maestro.

O MCP local `mobile-next` e sua árvore Node foram removidos: não são necessários
ao CI Android, não substituem os testes instrumentados e não fazem parte do
fluxo de validação local. Não instalar dependências npm específicas de MCP nem
iniciar ADB/AVD para QA local.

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
BLOCKED. Confirma ainda que nomes/mensagens sintéticos não vazam. Esses scripts
de verificação não executam Maestro.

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
