# Checkpoint do Zelo

**Data:** 2026-12-29
**Referência:** base `9936d8c7b767b791b9cab36076fa84e34612b0b0` (Z003, PR #10).
Este retrato descreve somente o código e o plano nessa base; não é status sempre atual.

## Integrado nesta primeira iteração

- **Z000/Z014:** processo, plano e baseline Android 12+; API 31 e 35 em emuladores,
  sem prometer comportamento uniforme em aparelhos/OEM.
- **Z001/Z015:** módulo Android Kotlin/Compose, wrapper e APK de prévia; QA conduz
  integração pelo fluxo e skill próprios.
- **Z002:** CI de PR com gates Android e emuladores Google APIs API 31/35; exige
  `/dev/kvm` acessível e aceleração funcional, falhando fechado se indisponíveis.
- **Z006:** perfil validado e persistido localmente em DataStore v3, incluindo
  referências de contatos e números regionais de emergência, com migração e testes.
- **Z003:** prova mecânica Device Owner em AVD descartável. API 31 passou; API 35
  AOSP/default passou, mas API 35 Google APIs ficou BLOCKED por rejeição do DPM
  (contas no dispositivo). A prova usa APK debug `testOnly`, admin vazio e não
  aplica políticas: não comprova Device Owner de produção nem quiosque.
- **Z016:** requisito da tela própria de emergência formalizado no contrato e
  design; a tela e o fluxo ainda não estão implementados.

## Em andamento ou pendente — não considerar integrado

- **Z004:** Home ainda é prévia estática; teste do layout estreito/fonte grande
  não substitui o aceite de TalkBack, launcher e retorno/Home.
- **Z005:** catálogo/resolução de apps está em correção; não há experiência completa
  conectada à Home.
- **Z007:** PIN e harness de reinício estão em correção; não declarar administração
  autenticada pronta.
- **Z008:** recuperação autenticada e retirada controlada ainda pendentes.
- **Z009:** integração da Home, apps, contatos, emergência e editor pendente.
- **Z010:** políticas de quiosque pendentes e dependem de Z008, Z009 e Z017.
- **Z011:** manutenção temporária pendente, após Z010.
- **Z012:** E2E real das histórias U1–U6 e guia de instalação/atualização/
  recuperação/desprovisionamento pendentes; testes unitários ou instrumentados
  isolados não equivalem a esses cenários.
- **Z013:** validação de publicação/atualização pendente, após Z012.
- **Z017:** tela própria de emergência, configuração e testes em API 31/35 pendentes;
  requisito formalizado não significa funcionalidade entregue.

## Limites importantes

- Sem bloqueio deliberado: não há Lock Task nem políticas de Device Owner aplicadas.
- A prova test-only não valida produção, remoção de owner de produção, recuperação
  de políticas, nem comportamento Google APIs API 35. O gate CI Google APIs é
  independente e permanece obrigatório.
- Não afirmar que U1–U6, recuperação, Keystore/admin, emergência ou homologação
  estão concluídos com base apenas no bootstrap e nos testes atuais.
