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

- API 31: PASS (provisionamento, diagnóstico, remoção test-only e novo launch).
- API 35: BLOCKED no `dpm set-device-owner`, que retornou
  `Not allowed ... because there are already some accounts on the device`,
  apesar de AVD privado novo com `-wipe-data`. O diagnóstico auxiliar de
  `dumpsys account` é inconsistente entre as imagens (API31 contou uma entrada e
  passou; API35 não encontrou a forma textual consultada), então não prova a
  causa nem invalida a precondição reportada pelo próprio DPM. O AVD foi removido pelo cleanup;
  provisionamento/saída API 35 não foram comprovados. Não contornar a validação
  DPM nem alterar conteúdo de sistema para forçar aceite.
- AVDs de prova e connected-test encerrados/removidos; artefatos da prova
  preservados em `/tmp/z003-proof-api31-1798560028-119670-10672` e
  `/tmp/z003-proof-api35-1798559942-118369-28817`. Relatórios instrumentados
  em `$HOME/.cache/zelo-z002/z003-connected-api31` e
  `$HOME/.cache/zelo-z002/z003-connected-api35`.

Antes de rodar nos AVDs reais, `scripts/test-z003-device-owner-proof.sh`
substitui ferramentas por mocks e comprova que identidade QEMU incorreta impede
qualquer `dpm`. Também injeta TERM e INT durante a espera de boot, verifica
exit codes 143/130, limpeza somente do AVD mock próprio e preservação de logs.

## Limitações e coordenação

- A rodada API 35 exige diagnóstico/decisão PM; não foi considerada PASS.
- Gates compile/unit/lint/assemble e testes instrumentados continuam necessários.
- Nenhum teste de emergência/chamada real faz parte da prova.
- A branch ainda se baseia em `79ebdf6`; `origin/main` avançou. Não houve merge:
  PM/QA deve decidir e coordenar atualização antes da homologação.
