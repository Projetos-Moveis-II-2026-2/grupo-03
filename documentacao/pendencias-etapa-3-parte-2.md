# Etapa 3 – Parte 2: repositórios assíncronos e resiliência

## Implementado

- `FlashcardRepository` consulta `cards_vocabulario` e converte linhas com `CardIngles.fromJson`.
- `QuestaoRepository` consulta `questoes_simulado` e converte linhas com `QuestaoSimulado.fromJson`.
- Os dados embarcados continuam como fallback offline. O conteúdo remoto válido fica em cache em memória durante a sessão; falhas e respostas vazias não apagam esse cache.
- Cada repositório compartilha uma requisição em andamento, inclusive quando uma atualização explícita é solicitada. `carregar(atualizar: true)` força nova consulta quando não há requisição em andamento.
- As telas mostram carregamento inicial, mantêm o conteúdo disponível enquanto atualizam, exibem erro quando não há conteúdo e oferecem “Tentar novamente”. O retry chama o repositório com `atualizar: true`.
- Os intervalos SRS e o progresso geral ficam em `SharedPreferences` como cache offline e são sincronizados com `progresso_srs_usuario` (ver abaixo).
- Os intervalos SRS e os decks gerados são salvos localmente por conta (chave com o UUID do usuário).

## Integração Supabase e autenticação

`main.dart` inicializa Supabase com `SUPABASE_URL` e `SUPABASE_PUBLISHABLE_KEY`. `ConteudoApi` usa o mesmo `SupabaseClient`, sua URL e chave pública para PostgREST. Se há sessão Supabase ativa, o cabeçalho `Authorization` usa o access token dessa sessão; sem sessão, usa a chave pública. Login, cadastro e recuperação de senha usam Supabase Auth em `SessaoUsuario`.

Execute o app fornecendo os valores do projeto por `--dart-define=SUPABASE_URL=...` e `--dart-define=SUPABASE_PUBLISHABLE_KEY=...`. São os dados públicos de conexão do projeto; não inclua `service_role`, senhas ou tokens em código, documentação ou logs.

## Sincronização remota (concluída em 01/12/2026)

Esquema usado (`progresso_srs_usuario`): PK `(usuario_id, tipo_item, item_id)`, FK `usuario_id → auth.users` com `ON DELETE CASCADE`, `tipo_item ∈ {flashcard, questao, geral}` e RLS de leitura, inserção, atualização e exclusão restrita a `auth.uid() = usuario_id`.

| `tipo_item` | `item_id` | Conteúdo |
|---|---|---|
| `flashcard` / `questao` | id do cartão ou questão (inclui decks gerados) | `repetition`, `ease_factor`, `interval_days`, `next_review`; `dados_progresso.ultimaRevisao` |
| `geral` | `geral` | `ProgressoEstudo.toJson()` inteiro em `dados_progresso` (ofensiva, minutos, conquistas, erros por palavra...) |

Funcionamento (`lib/services/sincronizacao_progresso.dart`):

- **Offline primeiro:** telas leem e gravam o `SharedPreferences`; o envio ao Supabase acontece em seguida, via upsert (`on_conflict=usuario_id,tipo_item,item_id`).
- **Ao entrar na conta** (login ou app aberto com sessão salva): baixa as linhas do usuário, aplica as que são mais recentes e envia as que só existem ou são mais novas no aparelho.
- **Conflitos:** vence a revisão mais recente de cada item (`ultimaRevisao`). No progresso geral vence o `atualizadoEm` mais recente; conquistas e expressões são unidas e a maior ofensiva é o máximo das duas.
- **Falhas** de rede, sessão ou permissão não apagam nada local: o envio fica pendente e é repetido no próximo salvamento ou na próxima entrada na conta.
- Só sincroniza com usuário autenticado (UUID + JWT do Supabase Auth); sem sessão, o app funciona só localmente.

Limitação conhecida: se a mesma conta estudar em dois aparelhos offline ao mesmo tempo, as métricas somadas (minutos, blocos) da versão mais antiga se perdem; conquistas não.

## Validação

Os testes de repositório usam uma implementação controlada de `ConteudoApi`, sem depender de um projeto Supabase real. Verificam conversão, retry, deduplicação, fallback e preservação do cache, além da persistência local de intervalos SRS. `test/sincronizacao_progresso_test.dart` cobre o upsert, a conversão de linhas, a mescla, o reenvio após falha e o fluxo do progresso geral com uma tabela simulada.
