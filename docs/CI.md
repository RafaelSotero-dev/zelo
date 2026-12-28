# Pipeline e aceitação da CI

O workflow `.github/workflows/ci.yml` publica contextos estáveis `Zelo bootstrap`,
`Android gates (API 31)` e `Android gates (API 35)`. A toolchain usa Temurin
17.0.13+11, command-line tools 12266719, Gradle Wrapper 8.9 com checksum,
Android Gradle Plugin 8.7.3, Kotlin 2.0.21, compile SDK 35/build tools 35.0.0
e imagens Google APIs x86_64. O job instala
somente o canal estável e valida as revisões do SDK instaladas (plataformas 31
rev. 1 e 35 rev. 2, emulator 37.3.10, platform-tools 37.0.3, imagens API 31
rev. 14 e API 35 rev. 9). Mudança de revisão estável exige atualização explícita
dos valores e nova validação da matriz.

## Pendências de habilitação remota

Antes de Z002 abrir PR, QA deve aprovar o SHA final. Na consulta de proteção de
`main` feita durante esta correção, só `Zelo bootstrap` e `Zelo QA` constavam
como obrigatórios. Não alterar proteção enquanto os novos contextos ainda não
existirem. Após o primeiro PR publicar e completar as duas execuções Android,
CI/PM com permissão de administração deve incluir ambos os contextos Android
nos required status checks, preservando `Zelo bootstrap`, `Zelo QA`, a exigência
de branch atualizada e as demais regras. Conferir a configuração remota de novo
antes de merge; não usar bypass.

## Demonstração de bloqueio e recuperação

Ainda não há evidência remota de falha bloqueante nem de PR verde. Após PR criado
com o SHA aprovado, CI deve testar o gate em uma mudança temporária no próprio
PR que faça somente `Android gates (API 31)` falhar de forma deliberada. Confirmar
que o contexto fica vermelho e que a proteção bloqueia o merge. Reverter essa
falha em um commit corretivo, publicar, pedir ao QA nova validação do novo SHA e
esperar os três checks obrigatórios verdes. Não integrar nem encerrar o trabalho
com a mudança negativa aplicada ou com QA desatualizado.

Os relatórios de lint, testes unitários e instrumentados são publicados como
artefatos separados por API, inclusive quando algum gate falha.
