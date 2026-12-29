# Design do Zelo

## Experiência

```text
          14:35                 ← cinco toques em 3 s → PIN
       segunda-feira
  [ Telefone ] [ WhatsApp  ]
  [ YouTube  ] [ Câmera    ]
  [ Galeria  ] [ Mensagens ]
  [      Emergência        ]
```

Material 3, fundo #FAFAFA, texto #171717, emergência #971B1B com texto branco. Margens 16 dp, espaços 12 dp, ícones originais 64 dp e rótulos a partir de 20 sp. Grade rolável, uma coluna se necessário, emergência fixa acima da navegação. Respeitar insets. Sem gestos obrigatórios para ações diárias. Ação acessível “Administração” no relógio também exige PIN.

Administração: Apps e ordem → Aparência → Contatos → Emergência (números por categoria) → PIN → Manutenção → Retirar gestão. Mostrar prévia e cancelar sem salvar. Confirmar operações destrutivas separadamente. A tela própria de emergência, disponível sem PIN ao usuário na Home, apresenta polícia, bombeiros, ambulância e defesa civil. O cuidador configura em cada categoria o número apropriado ao país/região; não há números universais nem valores hardcoded. Tocar numa categoria configurada abre o discador nativo com o número preenchido, sem efetuar a chamada. Se a categoria não tiver número, abre o discador para digitação manual, sem pré-preenchimento. Isso não abre a tela própria no lockscreen nem contorna o keyguard; o acesso de emergência fornecido pelo sistema na tela bloqueada permanece disponível. Atalhos de contatos escolhidos mantêm confirmação antes de abrir.

## Um módulo `:app`, Kotlin e Compose

| Área | Responsabilidade e fronteira |
|---|---|
| `home` | Activity HOME/DEFAULT e UI; recebe estado e envia eventos, sem decisões de política. |
| `apps` | PackageManager, papéis padrão e intents; resolver componentes instalados, sem presumir pacotes Xiaomi/Google. |
| `profile` | DataStore: versão, lista ordenada de IDs, tamanho, contatos e dados de emergência configurados pelo cuidador por categoria. Só publicar perfil validado; persistir dados configurados sem prescrever formato nesta fronteira. |
| `admin` | Sessão em memória, relógio monotônico, PIN com verificador derivado com sal e proteção Keystore, atraso progressivo. Excluir segredos de backup. |
| `policy` | DeviceAdminReceiver e adaptador DevicePolicyManager; verificar propriedade, aplicar, ler de volta e desfazer políticas próprias. |

Fluxo: **preparação → prévia → protegido ⇄ manutenção → retirada**. Sem Device Owner, oferecer prévia explicitamente sem bloqueio. Antes da ativação exigir PIN, Home válida, telefonia/emergência verificadas e saída ensaiada. Nunca iniciar Lock Task com tela bloqueada ou cair em fixação de tela. Na retomada após desbloqueio reconciliar políticas e último perfil válido. Se falhar, desfazer a mudança e mostrar diagnóstico com acesso a emergência e recuperação autenticada.

Separar apps visíveis da lista técnica mínima (Zelo, apps escolhidos, componentes necessários de chamadas e seleção de mídia). Validar destinos externos, inclusive atividades na mesma tarefa. Testar `LOCK_TASK_FEATURE_BLOCK_ACTIVITY_START_IN_TASK`, Home, keyguard, notificações e informações do sistema; omitir Overview. Não liberar Ajustes inteiro para resolver dependências. Validar o comportamento funcional genérico em emuladores nas APIs baseline 31 e 35; peculiaridades OEM não fazem parte desse critério genérico. Não desativar pacotes do sistema em massa.

Manutenção: distinguir editor interno de saída temporária para Ajustes. Não confiar em timer Compose quando em segundo plano; provar retorno com processo encerrado antes de habilitar saída externa. Retirada: restaurar restrições próprias e Home, sair do quiosque e verificar estado. Distinguir suspensão de remoção do Device Owner; documentar quando reset for necessário. Não presumir que `dpm remove-active-admin` funcione em produção.

Referências: [Lock Task](https://developer.android.com/work/dpc/dedicated-devices/lock-task-mode) · [DevicePolicyManager](https://developer.android.com/reference/android/app/admin/DevicePolicyManager).
