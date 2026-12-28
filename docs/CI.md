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

## Emulador temporário e limpeza

`scripts/run-android-tests.sh 31|35` é o executor local e do job Android. Cada
execução escolhe nome/porta próprios, cria AVD em `$TMPDIR` e instala o hook
EXIT/INT/TERM antes de iniciar ferramentas. O hook encerra apenas o PID do
emulador criado, remove somente o AVD nomeado e diretório temporário daquela
execução, preserva o código original de teste e transforma sucesso em falha se
a limpeza falhar. Não encerra o servidor ADB, não toca SDK/cache compartilhado,
AVDs externos, dispositivos externos nem relatórios. Execuções paralelas são
desaconselhadas: use uma por vez devido à memória e à porta reservada.

SIGKILL, queda de host ou desligamento abrupto não executam traps. Após esse
caso, confirme primeiro que a execução proprietária terminou; remova apenas
`$TMPDIR/zelo-android.*` e o AVD temporário identificado pelo nome `zelo-*`
da execução, nunca AVDs de usuário. O GitHub usa o mesmo executor e coleta
artefatos com `always()`, após o trap. Não se alega limpeza em queda/SIGKILL.
