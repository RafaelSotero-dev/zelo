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

Os relatórios de lint, testes unitários e instrumentados são publicados como
artefatos separados por API, inclusive quando algum gate falha.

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
do dispatch antes de merge. QA pode revisar estática e autorizar push de
diagnóstico Z007; isso não é PASS. O workflow trusted continua PENDING e não
executa o harness nem qualquer alvo.

O caminho mínimo de prova usa o AVD efêmero já criado por
`scripts/run-android-tests.sh 31|35 --z007-process-restart`; não usa bwrap nem
um segundo launcher. Esse modo é destinado somente ao workflow trusted revisado
em runner GitHub-hosted. Variáveis de ambiente fazem um bloqueio contra execução
local acidental, mas não provam o provedor: a fronteira confiável é o workflow
revisado. O runner usa ADB privado/serial explícito, AVD recém-criado com wipe,
e aborta se as portas ou a lista de devices forem ambíguas.

`scripts/run-z007-proof-phases.sh` executa três seletores e falha se qualquer
um não retornar exatamente um teste PASS: (1) grava marcador, lockout e
BOOT_COUNT; (2) força stop somente nos pacotes Zelo do serial do job, confirma
que ambos não têm processo e valida sessão ausente/lockout preservado antes do
reboot; (3) reinicia o mesmo AVD e verifica BOOT_COUNT maior, sessão ausente,
lockout e autenticação Keystore. Não há chamadas telefônicas. O resumo do
harness escreve `z007-summary.txt` apenas no fim do cleanup. O resumo distingue
`GITHUB_SHA` (SHA main do dispatch) de `Z007_TASK_SHA` (SHA publicado da task);
não exige igualdade entre eles. Registra run/API, PASS/FAIL/SKIP e estado de
cleanup; PASS só é emitido após todas as fases e limpeza concluídas.
Boot do AVD tem deadline de 360 s; operações ADB de prova têm timeout padrão
de 20 s, instrumentação 90 s, criação do AVD 90 s e build Gradle 600 s.
Expiração resulta em FAIL/SKIP
classificado, nunca evidência positiva. INT/TERM devem completar teardown e
emitir resumo FAIL; SIGKILL não pode ser interceptado, então resumo ausente é
rejeitado pelo validador. O mesmo vale para interrupção/falha antes do trap ou
falha ao escrever o resumo. `stop_group` inspeciona processos com deadline
limitado antes e depois de TERM/SIGKILL; grupo sobrevivente ou inspeção
indisponível classifica cleanup como FAIL. Testes mockados simulam ambos os
negativos e verificam teardown após escalada a SIGKILL; falha ao remover
arquivos classifica `cleanup=FAIL`.

O bootstrap cobre o helper com ADB mockado, incluindo ordem das fases, processo
remanescente e fase falha. Isso não comprova reboot real nem elimina TOCTOU em
checagens de identidade. O helper revalida device único, `ro.kernel.qemu` e nome
do AVD antes de operações sensíveis; isso reduz erro de alvo, mas não elimina
TOCTOU. Falhas de `ss`, `pidof`, force-stop, identidade, reboot sem avanço de
`BOOT_COUNT` ou instrumentação devem falhar. A evidência preservável é somente
`z007-summary.txt` sanitizado; não armazenar nem publicar saída bruta de
ADB/instrumentação, PIN, logs Gradle/ADB/emulador/avdmanager ou relatórios
anteriores. O teste de mocks verifica essa ausência. `pidof` com código 1 e
saída vazia é tratado como “sem processo” somente após nova prova de identidade
do AVD; saída de erro, outro código, desconexão ou identidade inválida falha.
O parser exige exatamente um teste iniciado e concluído, um `OK (1 test)` e
`INSTRUMENTATION_CODE: -1`, rejeitando skip/assumption, saída incompleta ou
contagem diferente. O wrapper
legado `run-admin-process-restart-test.sh` está desativado para evitar seletores
obsoletos; `test-admin-process-restart-harness.sh` testa essa desativação. Depois
do preflight QA do código Z007, uma task
separada deve alterar o workflow trusted no default para invocar esse modo,
preservando `contents: read`, checkout sem credenciais persistentes, sem secrets
e sem self-hosted. Até esse merge, o workflow continua PENDING e a prova remota
está pendente. Cada commit exige nova revisão/prova; nenhuma evidência anterior
autoriza PASS do novo SHA.

**Bloqueios ainda não resolvidos:** fixtures de instrumentação são fixtures
mockadas no formato do AndroidJUnitRunner; não provam semântica real de `pidof`
em API 31/35. Mocks apenas verificam o tratamento dos retornos apresentados;
não substituem observação em AVD. O runner simples ainda não tem cobertura equivalente aos cenários
históricos de ownership tardio de sockets, guardian ADB morto nem reutilização
de PID; o teste legado que continha esses cenários foi desativado junto com o
harness antigo. Revalidar nome/propriedade do guest não prova isolamento do
processo AVD. O helper não vincula criptograficamente checkout/APKs ao SHA da
task; `GITHUB_SHA` e `Z007_TASK_SHA` são campos independentes, apenas de formato.
O workflow trusted separado precisa verificar remotamente o SHA da task e a
procedência dos APKs; deve validar o resumo com
`scripts/validate-z007-summary.sh` e permitir upload somente desse arquivo.
Falha ao remover qualquer arquivo bruto bloqueia a prova (`cleanup=FAIL`); se
SIGKILL impedir a escrita do resumo, a ausência dele deve falhar fechado no
validador/workflow. Não declarar isolamento nem PASS remoto antes desses gates
e da prova real em API 31/35.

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
e remove AVD apenas após validar posse. Logs Gradle, emulator, ADB e avdmanager
permanecem acessíveis no caminho `run=... artifacts=...` impresso pelo executor;
workflow os inclui no artifact `android-reports-api-*`. Exit code de teste/sinal
é preservado; se o teste passou, falha de cleanup vira erro. SIGKILL/queda não
executam traps: após confirmar que os processos da execução terminaram, confira
o arquivo OWNER e remova somente `$root/avd`; preserve logs e relatórios. Não
apague SDK/cache, AVD externo ou dispositivos. Rodar um AVD de cada vez por
pressão de memória.

O teste `returningFromSystemHomeReopensSamePreview` envia Home ao sistema,
aguarda a Activity sair de STARTED e relança o pacote, então verifica textos
visíveis. Isso demonstra saída via Home e reabertura da Activity por intent; não
testa Zelo como launcher padrão, persistência de perfil nem aceite U1.
