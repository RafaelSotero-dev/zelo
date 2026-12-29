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

2. Dev entra na worktree, implementa, testa e faz commits isolados. Não tocar em outra task, stash global ou arquivos principais. Entregar árvore limpa ao QA; nenhum escritor simultâneo.
3. QA revisa diff contra a base e executa a matriz abaixo. Falha retorna ao responsável na mesma task.
4. Dev executa `git fetch origin main` e `git merge --no-edit origin/main` **na branch da task**. Resolver conflitos ali, sem sobrescrever mudanças alheias. Se houver dúvida, parar e acionar PM.
5. Dev publica apenas a branch com `git push -u origin HEAD:refs/heads/task/Z004` (ajustar ID). QA repete todos os gates, mesmo sem mudança. Registrar task, SHA da base e HEAD, comandos, resultados e evidências sem dados pessoais. QA publica o status abaixo **antes do PR**. Nova mudança invalida o parecer.
6. Após PASS final, QA executa a [skill zelo-pr](../.opencode/skills/zelo-pr/SKILL.md). Se main avançar, voltar ao passo 4; se HEAD mudar, repetir o QA e validar novamente o PR existente.
7. QA confirma merge, encerra uso da worktree e executa a limpeza da skill pela raiz principal. Reportar ao PM qualquer pendência sem forçar remoção.

### Exceção Z019 — prova destrutiva Z007 em AVD

Somente para provar morte de processo/reboot em AVD descartável, QA pode aprovar
previamente escopo e segurança localmente e então autorizar a publicação da
branch `task/Z007` sem PR/merge/`Zelo QA=success`. A execução remota é acionada
manualmente no workflow Z019 do default branch e só aceita SHA que seja o HEAD
publicado de `task/Z007`, descendente do default branch. Nenhum script da task
é executado antes dessa confirmação. QA deve verificar a prova para o SHA exato,
revisar ausência de bypass e repetir as duas rodadas completas; qualquer commit
invalida a prova. Isso não relaxa nenhum gate ou aceite, não permite integrar
status pendente/failure e não expõe secrets. Sem harness compatível, runner/KVM
ou evidência verificável, resultado é BLOCKED (nunca PASS sintético).

## Aceite pré-PR e integração

Somente QA registra o resultado no commit publicado. Usar `failure` se bloqueado e `success` exclusivamente após PASS. O GitHub exige o status no SHA, mas a autoria por agente e a ordem de abertura são controladas pelo processo local.

```sh
gh api -X POST "repos/{owner}/{repo}/statuses/$(git rev-parse HEAD)" \
  -f context='Zelo QA' -f state="${resultado:?success ou failure}" -f description="${resumo:?Resumo do QA}"
```

## Gates em ambas as rodadas

- Sempre: `git diff --check origin/main...HEAD`, escopo, aceite, segredos e status limpo. Z000 sem remoto usa `main` local, valida JSON, modelos, links, sintaxe shell e cenários positivos/negativos dos hooks. Registrar pendência de revalidação remota.
- Desde Z001: `./gradlew :app:compileDebugKotlin :app:compileDebugAndroidTestKotlin :app:testDebugUnitTest :app:lintDebug :app:assembleDebug`. Compilação Kotlin é o typecheck. Executar também os demais linters configurados. Não suprimir falhas.
- UI, integração ou política: `./gradlew :app:connectedDebugAndroidTest` em emulador isolado e cenários da task no dispositivo aplicável. Sem aparelho exigido ou teste relevante, marcar BLOCKED. Não provisionar nem apagar aparelho pessoal sem autorização.
- GitHub Actions repete gates automatizados no PR. QA verifica evidências manuais. Sem aceite prévio do QA e PR verde não existe integração, nem para correções urgentes.
