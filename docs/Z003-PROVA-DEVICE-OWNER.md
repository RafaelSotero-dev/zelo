# Z003 — prova de Device Owner, saída e recuperação

## Resultado nesta revisão

**BLOCKED — prova em AVD não executada.** A worktree foi examinada em
`79ebdf6c9e034968c5d300bbfa8bcc23514d296f`. Na inspeção, `adb devices -l`
não apresentou dispositivos e não havia AVD em `~/.android/avd`. Além disso, o
APK atual é somente uma prévia: o manifest contém apenas uma Activity launcher,
sem `DeviceAdminReceiver`, metadados de política, fluxo de provisionamento,
Lock Task ou recuperação. Portanto, não há implementação que possa ser
provisionada como Device Owner e nenhuma alegação de sucesso pode ser feita.

Não foram executados comandos `dpm`, não foi feito provisionamento, chamada de
emergência, nem alteração em dispositivo pessoal. Nenhum estado persistente foi
criado. A prova deve aguardar implementação e coordenação de alterações no
manifest/Activity, e então rodar em AVD descartável isolado, uma API por vez.

## Roteiro seguro para a prova futura

1. Criar AVD descartável API 31 ou 35 em diretório exclusivo da execução e
   confirmar serial, versão e ausência de dados pessoais. Não usar o ADB padrão
   de uma sessão concorrente.
2. Instalar APK de debug e confirmar em diagnóstico que o app **não** é Device
   Owner antes do provisionamento. Usar `adb shell dpm set-device-owner` somente
   no AVD de teste limpo e com componente explicitamente confirmado pelo
   manifest; parar se o comando não identificar exatamente o componente esperado.
3. Verificar propriedade via API/diagnóstico e comportamento de saída planejada.
   Não ativar política que remova caminhos de recuperação ou interfira com
   telefonia/emergência.
4. Ensaiar recuperação/desprovisionamento somente no AVD. Confirmar que as
   políticas próprias foram restauradas, que o launcher e a Activity voltam a
   iniciar e que o aparelho não permanece preso em Lock Task.
5. Repetir em API 31 e API 35, salvar logs sem dados pessoais e destruir apenas
   o AVD cuja propriedade/raiz foi validada. Preservar relatórios da execução.

## Limitações / gates

- Este documento é evidência de bloqueio, não prova positiva de Device Owner,
  saída ou recuperação.
- Sem `DeviceAdminReceiver` e suporte correspondente no app, `dpm` não pode
  demonstrar o fluxo da aplicação. A implementação futura deve ser coordenada
  com as tasks que alteram manifest e composição da Activity.
- Gates de compilação/unit/lint/assemble e instrumentados API 31/35 continuam
  exigidos pelo FLUXO; este registro não os substitui.
- Não testar discagem real de emergência. Verificar somente acesso ao discador
  sem iniciar chamada.
