# Z003 — prova de Device Owner, saída e recuperação

## Resultado nesta revisão

**BLOCKED — prova em AVD ainda não executada.** Foi adicionado um
`DeviceAdminReceiver` vazio, declarado no manifest, com `<uses-policies />`
vazio. Isso permite verificar a mecânica de Device Owner sem implementar nem
aplicar políticas, iniciar Lock Task ou mudar a Activity. O APK continua sendo
uma prévia; não há fluxo da aplicação para saída/recuperação.

Não foram executados comandos `dpm`, não foi feito provisionamento, chamada de
emergência, nem alteração em dispositivo pessoal. Nenhum estado persistente foi
criado. A prova deve rodar em AVD descartável isolado, uma API por vez, após
janela de execução aprovada pelo PM.

## Roteiro seguro para a prova futura

1. Criar AVD descartável API 31 ou 35 em diretório exclusivo da execução e
   confirmar serial, versão e ausência de dados pessoais. Não usar o ADB padrão
   de uma sessão concorrente.
2. Instalar APK de debug e confirmar `dumpsys device_policy` sem owner. Usar
   `adb shell dpm set-device-owner org.zelo/.Z003ProofAdminReceiver` somente no
   AVD limpo. Parar se o comando apontar componente diferente.
3. Confirmar em `dumpsys device_policy` que o owner é o componente esperado.
   Como o receiver não declara políticas, ensaiar a saída da mecânica de owner
   com `adb shell dpm remove-active-admin` nesse AVD. Se a versão negar, resetar
   apenas o AVD descartável. Não chamar APIs de política nem ativar Lock Task.
4. Confirmar após remoção/reset que não há Device Owner e que launcher/Activity
   iniciam. Isso não demonstra recuperação de políticas futuras nem remoção em
   produção.
5. Repetir em API 31 e API 35, salvar logs sem dados pessoais e destruir apenas
   o AVD cuja propriedade/raiz foi validada. Preservar relatórios da execução.

## Limitações / gates

- O receiver mínimo demonstra apenas capacidade de provisionamento como owner.
  Não implementa adaptador de políticas, Lock Task, saída autenticada, restauração
  de restrições/Home nem remoção de Device Owner em produção.
- Foi evitada alteração da Activity e do Gradle; o manifest segue compatível com
  futura integração Z010. O receiver não é recurso de provisionamento de produção.
- Gates de compilação/unit/lint/assemble e instrumentados API 31/35 continuam
  exigidos pelo FLUXO; este registro não os substitui.
- Não testar discagem real de emergência. Verificar somente acesso ao discador
  sem iniciar chamada.
