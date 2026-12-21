# HARNESS-FLOW-R2. Повторная проверка Verifier

**PASS по двум исправлениям** на `49bdf1c2393a3f69bb75f7bdeefa8363717db180`, дерево `329a31b54e70fc4ba99ace233310b0fd33d9dffe`, относительно `8c3a8056f44c38408156e07b6e8825ee578cad3f`. Рабочая копия Windows чистая, git diff --check прошёл.

1. Пройден тест test_parent_link_cannot_substitute_event_from_another_work_order. В независимой временной Git-оснастке проверил и подмену родительского каталога через Windows junction при полностью одинаковых байтах обоих событий. Обычный файл без ссылки принят. После перенаправления каталога проверка с пакетным чтением и без него вернула EVENT_WORKTREE_MUTATION_DETECTED.
2. Два запуска CONTROL_DEVELOPMENT.ps1 -Plan на текущем V0 вернули код 0 при сдвиге main с 3d7672cb до e3e9a3b9. Статус MAIN_MOVED_REVIEW_REQUIRED, действие BLOCK_CONTINUATION. План и маршрут согласованы, DIRECTOR должен выполнить RUN_MAIN_MOVEMENT_EPOCH_AUDIT_AND_ROUTE_RESULT. В ответе PLANNING_ONLY, 0 исполнителей, EPOCH_NOT_CONTINUABLE, runtime_mutation=FORBIDDEN, runtime_authorized=false и mission_exit_allowed=false.
3. Полный JSON успешно проверен через jsonschema.validate по validation/harness/control-development-output.schema.v1.json. При удалении v0_mvp_gate из копии ответа валидатор вернул ожидаемую ошибку обязательного поля.

Восстановление эпохи, полная CI и завершение роли проверяются в родительской сессии. Продуктовая приёмка и слияние в этот вердикт не входят.
