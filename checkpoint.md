# Checkpoint do Zelo

**Data:** 2026-12-29
**Referência:** base `556678727de830ee646ca1459018481b03b29f85` (main após Z019). Retrato datado, não status imutável.

## Integrado na primeira iteração

- **Z001/Z015:** módulo Kotlin/Compose e wrapper; fluxo de QA/skill.
- **Z002:** CI com quatro checks, limpeza/AVD e gates Android.
- **Z003:** prova debug `testOnly` em API 31 Google e API 35 AOSP. API 35 Google APIs teve bloqueio de Device Owner; não comprova provisionamento de produção, políticas nem quiosque.
- **Z005:** catálogo/resolução por intents, inclusive telefonia, sem iniciar chamada.
- **Z006:** DataStore v3 com contatos/referências e números opcionais de emergência.
- **Z016:** requisito de tela própria de emergência formalizado, ainda não entregue.
- **Z019:** workflow manual de prova Z007 permanece PENDING/fail-closed; não executa a prova remota.

## Estado observado nas worktrees

- **Z004 — trabalho local não integrado** (`840173f35a863397c428b428b7446e6768ba88c3`): branch não ancestral de main; preview/tests 29/API. TalkBack não validado e retorno real pelo botão Home pendente.
- **Z007** (`021f2b5346e12972f62ec98e0eefc2fd3f60a1bf`): alterações não commitadas preservadas; não resetar. PIN não aprovado; provas de processo e reboot pendentes. Falha ou ausência de evidência na prova de morte do processo/reboot mantém Z007 BLOCKED, nunca PASS; tasks independentes podem continuar.

## Pendências e retomada

- **Primeiro:** preservar Z007 intacta; formalizar decisões abaixo no plano em task/worktree próprias e alinhar Z004/Z007. Depois implementar por dependências e QA; nunca editar a checkout main.
- Decisões de retomada do usuário, ainda a formalizar no plano (não implementadas): avaliação externa/manual de acessibilidade, incluindo escuta TalkBack, na homologação quando houver versão de teste (Z012), sem remover testes automatizados; implementar e validar retorno real Home em Z010, preservando U1 e E2E Z012; provar morte de processo e reboot do PIN em emulador efêmero GitHub-hosted já existente, sem novo sandbox customizado. Exige workflow confiável revisado, SHA aprovado e sem secrets; processo antes e reboot depois em API 31/35, QA em duas rodadas antes do PR.
- **Z008–Z013:** recuperação/retirada, integração, política, manutenção, E2E/homologação e publicação continuam conforme dependências do plano; não presumir concluídos.
- **Z017:** tela própria acessível sem PIN com polícia, bombeiros, ambulância e defesa civil; cuidador configura números regionais, categoria sem número abre discador vazio e configurada preenche sem chamar. Emergência do sistema continua no lockscreen; atalhos de contatos preservam confirmação. Agenda de contatos, permissão/UX e integração Z009 permanecem futuras.
- Não afirmar cobertura OEM, prazos ou status imutáveis; requisito formalizado não é funcionalidade entregue.
