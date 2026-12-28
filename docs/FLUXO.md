# Operação Git e agentes

Abrir o OpenCode na worktree da task para carregar `opencode.json`. PM: GPT 6 Luna padrão. Dev1–4: Luna low. QA: GPT 6 Astra low. CI herda o modelo do PM. Se a sessão tiver modelo explícito, conferir antes de delegar. PM entrega ID, caminho absoluto, SHA base, arquivos reservados, histórias, aceite e testes. Cada agente verifica `pwd`, `git status -sb` e `git worktree list` antes de agir. Nunca usar caminhos relativos à sessão de outro agente.

## Preparar o clone

Na primeira checkout que contém estes arquivos, rode `sh scripts/install-hooks.sh`. Repetir em cada clone e após atualizar hooks. A instalação é local ao repositório e compartilhada por suas worktrees. Git não impede edições soltas; os hooks barram commits fora da worktree correspondente, merges locais na base e push para main. Hooks locais podem ser contornados e não comprovam aprovação.

**Servidor obrigatório:** publicar a referência inicial vazia de main antes de integrar qualquer task. Configurar proteção sem bypass, inclusive administradores: PR obrigatório, pelo menos uma aprovação independente, invalidar aprovações antigas, resolver discussões, exigir branch atualizada e checks obrigatórios verdes, proibir exclusão, push direto e force push. Z000 exige revisão e validação de bootstrap; tornar os checks Android obrigatórios assim que disponíveis. Sem remoto ou proteção, parar antes da integração. QA não substitui a aprovação formal do PR.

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
5. QA repete todos os gates, mesmo sem mudança. Registrar task, SHA da base e HEAD, comandos, resultados e evidências sem dados pessoais. Nova mudança invalida o parecer.
6. CI verifica `git merge-base --is-ancestor origin/main HEAD`, ausência de conflitos e árvore limpa. Publica `git push -u origin HEAD:refs/heads/task/Z004` (ajustar ID), abre PR para main com aceite e evidências. Só integrar pela plataforma após PASS do QA, checks e aprovações no SHA atual. Se main avançar, voltar ao passo 4. Preferir merge commit para comprovar ancestralidade.
7. CI confirma PR integrado no servidor. Na raiz principal, executar abaixo apenas com worktree limpa, sem sessões ativas e SHA integrado. Se a branch remota já foi apagada, omitir a última linha. Nunca forçar limpeza.

   ```sh
   git fetch origin main
   git merge-base --is-ancestor "task/$id" origin/main &&
     git worktree remove ".worktrees/$id" &&
     git branch -d "task/$id"
   git push origin --delete "task/$id"
   ```

## Aprovação do CI

QA registra no PR pela conta do proprietário um comentário com primeira linha `QA: PASS <SHA completo>` ou `QA: BLOCKED <SHA completo>` e evidências nas linhas seguintes. CI aguarda os checks verdes e aplica `gh pr edit NUMERO --add-label ci-review`. Para repetir, remover e reaplicar a etiqueta. O workflow não executa código do PR; envia revisão por `github-actions[bot]` vinculada ao SHA. Não faz merge. Verificar `gh pr view NUMERO --json reviewDecision,mergeStateStatus,reviews` antes de integrar. Se o GitHub não contabilizar o bot, exigir outro revisor autorizado.

QA e CI locais compartilham a conta do proprietário. A separação dos agentes é operacional; o GitHub distingue a identidade do bot, não a autoria de cada agente local. A permissão de aprovação vale para todos os workflows do repositório com `pull-requests: write`. Revisar alterações de workflows antes de autorizar.

## Gates em ambas as rodadas

- Sempre: `git diff --check origin/main...HEAD`, escopo, aceite, segredos e status limpo. Z000 sem remoto usa `main` local, valida JSON, modelos, links, sintaxe shell e cenários positivos/negativos dos hooks. Registrar pendência de revalidação remota.
- Desde Z001: `./gradlew :app:compileDebugKotlin :app:compileDebugAndroidTestKotlin :app:testDebugUnitTest :app:lintDebug :app:assembleDebug`. Compilação Kotlin é o typecheck. Executar também os demais linters configurados. Não suprimir falhas.
- UI, integração ou política: `./gradlew :app:connectedDebugAndroidTest` em emulador isolado e cenários da task no dispositivo aplicável. Sem aparelho exigido ou teste relevante, marcar BLOCKED. Não provisionar nem apagar aparelho pessoal sem autorização.
- CI repete gates automatizados no PR e verifica evidências manuais. Sem PR aprovado não existe integração, nem para correções urgentes.
