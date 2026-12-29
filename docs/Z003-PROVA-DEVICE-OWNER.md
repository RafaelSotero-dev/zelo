# Z003 — prova de Device Owner em AVD descartável

## Limites de segurança

O receiver existe somente em `app/src/debug` e a sobreposição debug marca o
APK como `android:testOnly="true"`. O manifest main/release não declara
`DeviceAdminReceiver`. O receiver não solicita políticas (`<uses-policies />`
vazio) e não implementa Lock Task. Não usar APK debug fora de AVD descartável.

O harness `scripts/z003-device-owner-proof.sh API` cria AVD/ADB exclusivos,
valida o dono do socket ADB privado, serial único, processo emulator filho,
argumentos `-avd`/`-port`, `ro.kernel.qemu=1` e `ro.boot.qemu.avd_name` antes
de qualquer `dpm`. Todos os comandos ADB usam `-P` privado e serial explícito;
não acessam o servidor ADB padrão. Timeout/falha/sinal encerram apenas grupos
próprios e removem apenas `$root/avd` se o marcador `OWNER` ainda comprova posse.
Logs permanecem no `run=... artifacts=...` impresso.

## Resultados executados

O harness instala APK debug test-only, verifica ausência inicial de owner,
provisiona exatamente `org.zelo/.Z003ProofAdminReceiver`, confirma o diagnóstico
por `dumpsys device_policy`, executa `dpm remove-active-admin` (permitido para
admin test-only) e verifica ausência do owner e novo launch de MainActivity.
Nenhuma policy/Lock Task é aplicada e nenhuma chamada é iniciada.

`remove-active-admin` nesta prova demonstra apenas remoção do admin test-only
no AVD. **Não** demonstra a remoção de Device Owner em produção nem recuperação
de políticas, launcher ou estado que uma implementação Z010 venha a aplicar.
Se o comando for recusado, o harness falha e destrói somente o AVD criado; não
substitui o resultado por uma alegação de remoção.

- API 31: PASS após merge (provisionamento, diagnóstico, remoção test-only e
  novo launch); diagnóstico sanitizado não encontrou entradas visíveis de conta,
  e setup/device_provisioned já estavam completos.
- API 35: BLOCKED no `dpm set-device-owner`, que retornou
  `Not allowed ... because there are already some accounts on the device`,
  apesar de AVD privado novo com `-wipe-data`. O diagnóstico sanitizado da
  última tentativa deu zero entradas visíveis em `dumpsys account`/`cmd account
  list`, porém `user_setup_complete=1` e `device_provisioned=1`; a imagem Google
  APIs concluiu setup automaticamente. Isso não prova ausência de contas
  internas que DPM considera, nem permite ignorar sua rejeição. O AVD foi
  removido pelo cleanup; provisionamento/saída API 35 não foram comprovados.
  Não alterar setup/account/security para forçar aceite.
- AVDs de prova e connected-test encerrados/removidos; artefatos da prova
  preservados em `/tmp/z003-proof-api31-1798560645-128579-11546` e
  `/tmp/z003-proof-api35-1798560474-126032-7456`. Relatórios instrumentados
  após merge: 12 testes passaram em cada API, relatórios em
  `$HOME/.cache/zelo-z002/z003-merged-connected-api31` e
  `$HOME/.cache/zelo-z002/z003-merged-connected-api35`. Logs da prova
  sanitizados para remover material de chave ADB do host.

Antes de rodar nos AVDs reais, `scripts/test-z003-device-owner-proof.sh`
substitui ferramentas por mocks e comprova que identidade QEMU incorreta impede
qualquer `dpm`. Também injeta TERM e INT durante a espera de boot, verifica
exit codes 143/130, limpeza somente do AVD mock próprio e preservação de logs.

## Limitações e coordenação

- A rodada API 35 exige diagnóstico/decisão PM; não foi considerada PASS.
- O roteiro oficial Android para desenvolvimento de dedicated device instrui
  verificar que não há contas antes de `adb shell dpm set-device-owner`:
  https://developer.android.com/work/dpc/dedicated-devices/cookbook#development-setup
  A documentação não orienta contornar o erro. SDK local contém apenas imagens
  `google_apis` para API31/35, sem imagem AOSP disponível; trocar/instalar outra
  imagem alteraria o baseline e exige decisão PM.
- Gates compile/unit/lint/assemble e testes instrumentados continuam necessários.
- Nenhum teste de emergência/chamada real faz parte da prova.
- A branch ainda se baseia em `79ebdf6`; `origin/main` avançou. Não houve merge:
  PM/QA deve decidir e coordenar atualização antes da homologação.
