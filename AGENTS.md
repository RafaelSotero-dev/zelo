# Zelo — contrato de trabalho

Objetivo: tornar um Android simples de usar para idosos e pessoas que precisam de uma tela previsível, com apps escolhidos pelo cuidador e proteção contra saídas acidentais.

**Limites:** apenas um APK Android, não um SO, ROM ou versão para iOS. Sem microtransações, anúncios ou assinatura. Não promete resistir a ataques deliberados.

## Regras

- O QA é responsável pelo PR. A revisão local limita-se a diff, código e aceite da task; não executar gates locais. O GitHub Actions executa os gates automatizados. Após a análise, usar a [skill zelo-pr](.opencode/skills/zelo-pr/SKILL.md) e integrar somente com checks remotos verdes. A transição ainda conflita com a política integrada de duas rodadas locais; parar e reportar ao PM, sem declarar PASS, até decisão explícita.

- KISS: a solução mais simples que satisfaz o aceite. Prefira APIs oficiais, um módulo e mudanças pequenas. Nada de abstrações ou dependências especulativas.
- O código é a fonte da verdade. Em qualquer dúvida, leia primeiro implementação, manifest, configuração, testes e histórico; não execute reprodução local. Se faltar código ou houver divergência com o requisito, registre a lacuna e leve a decisão ao PM. Não invente comportamento nem altere o aceite para passar.
- Leia [design](docs/DESIGN.md), [plano](docs/PLANO.md) e [fluxo obrigatório](docs/FLUXO.md) antes de agir. Toda mudança, inclusive documentação, requer branch e worktree exclusivas por task. Worktrees novas são exclusivas para novas features/tasks, nunca para atividades auxiliares da própria task: documentação, revisão e correções auxiliares pertencem à branch e worktree da task existente, com um escritor por vez. Não execute builds, testes, linters, scripts de verificação, MCP, Maestro ou emuladores localmente; esses gates rodam no GitHub Actions. Nunca edite a checkout principal, compartilhe uma worktree entre implementadores ou integre diretamente na main.

## Requisitos funcionais

- F1: Home padrão com relógio, ícones e nomes grandes, ordem e tamanho configuráveis; voltar pelo botão Início e recuperar a tela após reinício/desbloqueio.
- F2: selecionar apps instalados. Perfil inicial sugerido: Telefone, SMS, WhatsApp, YouTube, Câmera e Galeria. Usar apps originais, sem limitar tempo ou conteúdo. Preservar volume, chamadas, notificações e compartilhamento entre autorizados.
- F3: Device Owner e Lock Task multiapp. Impedir acesso casual a apps não autorizados, recentes, ajustes e instalação/remoção fora da administração.
- F4: PIN do cuidador para editar perfil, acessar ajustes temporariamente, trocar PIN, suspender e reativar. Encerrar sessão ao bloquear ou após 2 min de inatividade; persistir perfil localmente.
- F5: oferecer uma tela própria de emergência acessível ao usuário sem PIN do cuidador, com categorias polícia, bombeiros, ambulância e defesa civil. O cuidador pode configurar para cada categoria o número adequado ao país/região, sem números universais nem hardcode. Uma categoria configurada abre o discador nativo com o número preenchido, sem iniciar a chamada; categoria sem número abre o discador sem pré-preenchimento para digitação manual. Manter também o acesso à emergência do sistema na tela bloqueada: isso não implica que a tela própria esteja disponível no lockscreen nem bypass do keyguard. Atalhos para contatos escolhidos continuam exigindo confirmação antes de abrir.
- F6: diagnóstico de provisionamento, recuperação e retirada controlada da gestão com explicação dos efeitos.

## Requisitos não funcionais

- N1: Kotlin, Android 12+ (API 31), target/homologação baseline API 35. Comprovar critérios funcionais em emuladores isolados nas APIs relevantes, incluindo no mínimo API 31 e API 35 nos gates do plano. Não presumir pacotes/componentes OEM; não prometer cobertura de peculiaridades OEM ou universalidade de hardware. Sem root, servidor, ROM personalizada ou serviço de acessibilidade para bloqueio.
- N2: pt-BR em recursos traduzíveis; TalkBack, contraste de texto ≥ 4,5:1, alvos ≥ 56 dp, fonte a 200% sem perder ações.
- N3: gestão offline, permissões mínimas, sem telemetria, PIN em claro, dados pessoais nos logs ou segredos versionados.
- N4: falhas de configuração não podem prender o usuário sem recuperação. Testar reboot, atualização e perda de apps antes de liberar.
- N5: código aberto GPL-3.0, build reproduzível por wrapper com versões fixadas e gates obrigatórios.

## Histórias de usuário

| ID | Como… quero… para… | Aceite observável |
|---|---|---|
| U1 | Usuário, reconhecer meus apps e voltar ao início para não me perder | Abro cada app e Home retorna ao mesmo perfil, mesmo após reiniciar (F1–2). |
| U2 | Usuário, atender ligações e enviar fotos para manter contato | Atendo com tela apagada, ajusto volume e envio foto pelo WhatsApp (F2). |
| U3 | Usuário, pedir ajuda sem depender do cuidador | Chego ao discador de emergência sem PIN administrativo (F5). |
| U4 | Cuidador, escolher apps e tamanho para adaptar o aparelho | Alterações persistem; PIN incorreto não autoriza edição (F1, F4). |
| U5 | Cuidador, evitar alterações acidentais para manter o aparelho funcional | Recentes, links e notificações não dão acesso a ajustes ou apps proibidos (F3). |
| U6 | Cuidador, fazer manutenção e recuperar o aparelho para corrigir problemas | Sessão expira, perfil volta e saída documentada é testada (F4, F6). |
