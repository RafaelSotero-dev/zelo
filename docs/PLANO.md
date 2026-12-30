# Plano de ação

PM distribui somente após merge das dependências. Cada linha é uma task e um PR. Usar issues/PRs para o estado corrente. QA conduz cada PR pela skill `zelo-pr`. CI nas entregas históricas Z000 e Z014 identifica o antigo responsável.

| ID | Responsável | Depende de | Escopo e condição de aceite |
|---|---|---|---|
| Z000 | CI | — | Publicar plano, agentes e hooks; testar bloqueios e proteger main antes do primeiro merge. |
| Z014 | CI | Z000 | Generalizar o alvo para aparelhos Android compatíveis sem requisito de marca/modelo; estabelecer baseline API 31/35 em emuladores isolados, sem alegação de cobertura de peculiaridades OEM. |
| Z001 | Dev1 | Z000 | Criar `:app`, wrapper, JDK compatível, Compose, licença, manifest e contratos mínimos do design. APK debug instala e abre prévia sem privilégios. |
| Z015 | Dev1 | Z001 | Substituir agente de integração por skill e scripts do QA; validar bloqueios, merge protegido e limpeza. |
| Z002 | Dev1 | Z001 | Pipeline obrigatório em PR, SDK fixado, emulador, relatórios e validação de hooks. Demonstrar falha bloqueante e execução verde. |
| Z003 | Dev3 | Z002, Z014 | Prova de Device Owner, saída e recuperação em emulador descartável. Registrar resultados e limitações sem impor bloqueio persistente. |
| Z004 | Dev1 | Z002 | `home`: grade com dados de teste, relógio e ações acessíveis. Testar 320 dp e fonte 200% com testes automatizados; a escuta TalkBack integra a homologação Z012 e o retorno real pelo botão Home é implementado e validado em Z010 (U1). |
| Z005 | Dev2 | Z002 | `apps`: catálogo e intents para apps, telefonia e emergência. Simular app ausente, múltiplos handlers e câmera sem permissão (U2–3). |
| Z006 | Dev4 | Z002 | `profile`: validar, persistir e recuperar perfil. Testar duplicados, corrupção e restart (U4). |
| Z007 | Dev4 | Z006 | `admin`: cadastro, validação, troca e expiração do PIN. Testar erro repetido, bloqueio, morte do processo, reboot e perda de chave (U4, U6). Provar morte do processo antes do reboot nas APIs 31 e 35, em emulador efêmero GitHub-hosted existente, sem novo sandbox customizado. Exigir workflow confiável revisado, SHA aprovado e ausência de secrets; manter BLOCKED sem evidência aprovada e executar as duas rodadas de QA antes do PR. |
| Z008 | Dev2 | Z003, Z005, Z007 | Recuperação autenticada, retirada e guia ADB. Ensaiar reversão após falha parcial antes de liberar Z010 (U6). |
| Z009 | Dev1 | Z004–Z007 | Conectar Home, discador, contatos e editor à prévia. Validar salvar/cancelar e perfil distinto do exemplo (U1–4). |
| Z010 | Dev3 | Z008, Z009, Z017 | `policy`: Home persistente, lista técnica, restrições, notificações e reboot. Implementar e validar retorno real pelo botão Home, preservando U1 e sua prova E2E em Z012. Validar links, recentes e rollback sem bloquear chamadas (U1–3, U5). A prova de Z017 deve estar integrada antes de impor política de quiosque. |
| Z011 | Dev4 | Z010 | Manutenção temporária e reaplicação após timeout, reboot ou falha. Provar retorno de Ajustes e negar acesso sem PIN (U6). |
| Z012 | Dev2 | Z011, Z014 | Testes ponta a ponta e guia de instalação, atualização, recuperação e desprovisionamento. QA repete U1–6 em emuladores isolados API 31 e API 35. Na homologação, com versão de teste disponível, realizar avaliação externa/manual de acessibilidade, incluindo escuta TalkBack, sem remover testes automatizados. |
| Z013 | Dev1 | Z012 | Validar licença, assinatura externa ao Git, checksum e atualização sobre versão anterior de teste. Publicar somente após homologação e autorização. |
| Z016 | PM | Z002 | Formalizar nos contratos funcionais e de design a tela própria de emergência com categorias polícia, bombeiros, ambulância e defesa civil, números configurados pelo cuidador por país/região, abertura do discador sem chamada automática e fallback manual para categoria não configurada. Distinguir explicitamente a tela própria do acesso de emergência do sistema no lockscreen, preservar confirmação dos atalhos de contatos, registrar persistência dos dados configurados sem inventar formato, e inserir Z017 como dependência de Z010. |
| Z017 | Dev4 | Z007, Z009 | Desenvolver a tela própria de emergência acessível sem PIN e a configuração/salvamento/cancelamento pelo cuidador de números por categoria. Testar categorias preenchidas (discador com número, sem chamada) e não configuradas (discador manual sem pré-preenchimento), acesso sem PIN, emergência do sistema na tela bloqueada e rollback. Validar emuladores API 31/35, acessibilidade em 320 dp e fonte 200%, persistência e migração de perfis. Não efetuar chamadas reais. |
| Z019 | Dev/CI | Z002, Z007 (contrato remoto da prova é requisito bloqueante de Z007 pós-merge Z019) | Workflow manual fail-closed no default que valida branch/SHA e main, sem executar harness Z007 atual não aprovado. Z019 exige duas rodadas e quatro checks normais; prova remota pós-merge Z019 bloqueia Z007 até contrato isolado/sanitizado e evidência API 31/35 revisados por QA. |
| Z021 | PM | Z020 | Formalizar no plano as decisões de retomada para acessibilidade, retorno Home e provas de processo e reboot do PIN, preservando os demais critérios e gates. |

Z003–Z006 formam a primeira onda paralela após as dependências. Serializar alterações em Gradle, manifest e composição da Activity. Falha de emergência, chamada, retorno ou recuperação bloqueia entrega; abrir task corretiva e repetir cenário. Testar acesso ao discador sem efetuar chamadas reais de emergência.
