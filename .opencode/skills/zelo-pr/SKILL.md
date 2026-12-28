---
name: zelo-pr
description: Executar como QA do Zelo após PASS final no SHA publicado para abrir ou retomar o PR, verificar gates, integrar e remover a worktree da task.
---

Somente o QA executa esta skill. Leia `docs/FLUXO.md`. Pré-requisitos: Bash, Git, gh autenticado, jq, duas rodadas aprovadas e status remoto `Zelo QA` publicado pelo QA. Confira alterações nos scripts antes de executá-los. Não use bypass.

1. Na raiz da worktree, use o SHA completo do parecer e evidências reais (task, base, comandos, resultados e aceite). O primeiro comando abre ou encontra o PR. Confira o número e a URL.

   ```bash
   scripts=.opencode/skills/zelo-pr/scripts
   bash "$scripts/pr.sh" abrir "$sha" "$titulo" "$evidencias"
   ```

2. Com os checks registrados, execute o comando abaixo. Aguarda os checks, revalida a branch e realiza merge protegido. Se um check ainda não apareceu ou o GitHub está calculando o estado, retome `integrar` quando disponível. Falha ou conflito volta ao Dev; nova base ou SHA exige revalidação. Não abra PR duplicado.

   ```bash
   bash "$scripts/pr.sh" integrar "$sha" "$numero"
   ```

3. Confirme que ninguém mais usa a worktree. Saia dela e execute na checkout principal em `main` limpa. O script atualiza por fast-forward e só remove referências integradas. Se houver bloqueio, preserve o trabalho e reporte ao PM.

   ```bash
   bash ".worktrees/$id/.opencode/skills/zelo-pr/scripts/limpar.sh" "$numero" "$sha"
   ```

Informe ao PM o parecer, URL, SHA aprovado, merge e limpeza. A skill não publica o próprio aceite.
