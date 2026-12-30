# Operação Git e agentes

Abrir o OpenCode na worktree da task para carregar `opencode.json`. PM: GPT 6 Luna padrão. Dev1–4: Luna low. QA: GPT 6.1 Terra com esforço padrão, responsável pela integração via skill `zelo-pr`. Se a sessão tiver modelo explícito, conferir antes de delegar. PM entrega ID, caminho absoluto, SHA base, arquivos reservados, histórias, aceite e testes. Cada agente verifica `pwd`, `git status -sb` e `git worktree list` antes de agir. Nunca usar caminhos relativos à sessão de outro agente.

## Preparar o clone

Na primeira checkout que contém estes arquivos, rode `sh scripts/install-hooks.sh`. Repetir em cada clone e após atualizar hooks. A instalação é local ao repositório e compartilhada por suas worktrees. Git não impede edições soltas; os hooks barram commits fora da worktree correspondente, merges locais na base e push para main. Hooks locais podem ser contornados e não comprovam aprovação.

**Servidor obrigatório:** PR obrigatório inclusive para administradores, zero revisões GitHub adicionais, discussões resolvidas, branch atualizada, checks `Zelo QA` e `Zelo bootstrap` verdes. Proibir exclusão, push direto e force push. Tornar os checks Android obrigatórios assim que disponíveis. Sem remoto ou proteção, parar antes da integração.

## Ciclo obrigatório

1. PM, na raiz do clone, substitui `Z004` pelo ID reservado. A checkout principal serve apenas à coordenação. Não reutilizar branch nem diretório.

   ```sh
   id=Z004
   git fetch origin main
   git worktree add -b "task/$id" ".worktrees/$id" origin/main
   git -C ".worktrees/$id" branch --unset-upstream
   ```

2. Dev implementa e commita na worktree da task, sem executar validações locais. Entrega ao QA o SHA e descrição do aceite; nenhum escritor simultâneo.
3. QA faz somente análise local de diff, código e aceite observável. Não executa compilação, testes, linters, scripts de verificação, MCP, Maestro nem emuladores. Divergência retorna ao Dev na mesma worktree.
4. Dev atualiza a branch com `origin/main` e publica somente a branch da task. QA abre ou retoma o PR após a análise, conforme a [skill zelo-pr](../.opencode/skills/zelo-pr/SKILL.md); os gates de compilação, unitários, lint, instrumentados e demais checks são executados pelo GitHub Actions.
5. QA integra somente após todos os checks remotos obrigatórios ficarem verdes; alteração de SHA/base exige nova análise e nova execução remota. Não inventar PASS nem usar bypass.
6. QA confirma merge, encerra uso da worktree e executa a limpeza da skill pela raiz principal. Reportar ao PM qualquer pendência sem forçar remoção.

**Transição pendente:** o fluxo atualmente integrado ainda exige duas rodadas de gates locais e aceite publicado antes do PR. Esta proposta substitui esses gates por análise local e CI remota, mas não revoga sozinha a regra integrada nem os pré-requisitos atuais da skill `zelo-pr`. Até decisão explícita do PM, reportar o conflito como bloqueio; não declarar conformidade ou PASS.

### Exceção Z019 — prova destrutiva Z007 em AVD

Somente para provar morte de processo/reboot em AVD descartável, QA pode aprovar
previamente escopo e segurança localmente e então autorizar a publicação da
branch `task/Z007` sem PR/merge/`Zelo QA=success`. A execução remota é acionada
manualmente no workflow Z019 após merge no default. Z019 é validado pelas duas
rodadas e quatro checks normais; dispatch remoto não é gate de Z019. O dispatch
é limitado a `refs/heads/main`, valida `GITHUB_SHA` contra main remoto atual,
e aceita apenas SHA igual ao HEAD publicado de `task/Z007`, descendente do main
atual. Se main avançar entre jobs, falha fechada. QA deve revisar estática e
autorizar publicação de Z007 antes do push; isso não equivale a aprovar o
harness remoto. O harness local atual não é aprovado para GitHub-hosted e o
workflow permanece deliberadamente PENDING/FAIL-CLOSED até contrato remoto
isolado, sanitização de evidência e revisão QA em Z007. A prova remota é
requisito bloqueante de Z007 pós-merge Z019, nunca PASS sintético. Qualquer
commit invalida aprovação/evidência. Não relaxa gate QA, permite status pendente/
failure integrado, nem expõe secrets.

## Aceite pré-PR e integração

Somente QA registra o resultado no commit publicado. Usar `failure` se bloqueado e `success` exclusivamente após PASS. O GitHub exige o status no SHA, mas a autoria por agente e a ordem de abertura são controladas pelo processo local.

```sh
gh api -X POST "repos/{owner}/{repo}/statuses/$(git rev-parse HEAD)" \
  -f context='Zelo QA' -f state="${resultado:?success ou failure}" -f description="${resumo:?Resumo do QA}"
```

## Revisão local e gates de CI

### Validação

QA localmente revisa somente diff, código e aceite da task. Não executa gates ou
interage com dispositivos. GitHub Actions mantém os checks automatizados e a
matriz Android API 31/35. O cenário `.maestro/preview-home.yaml` permanece
versionado; o workflow atual, porém, bloqueia Maestro por falta de prova
verificável de opt-out integral de telemetria. Não remover esse bloqueio nem
afirmar que Maestro executou: a exigência de fazê-lo em CI conflita com a
segurança ainda não comprovada e requer decisão do PM.

- QA revisa localmente escopo, código e aceite; não executa `git diff --check` como gate nem qualquer comando de validação.
- GitHub Actions executa compilação Kotlin/AndroidTest, unitários, lint, assemble e instrumentados em AVDs isolados API 31 e API 35. Falhas/ausências são bloqueantes.
- Maestro permanece bloqueado no workflow atual até haver prova de opt-out integral de telemetria aprovada. A solicitação de execução CI em ambas as APIs permanece pendente; não enfraquecer o bloqueio nem desativar CI.
- A política integrada de duas rodadas locais ainda conflita com esta mudança. Não registrar PASS/status de aceite nem executar a skill de integração enquanto o PM não resolver a transição.
