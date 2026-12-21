# Harness. Проверка фикстур Windows и ссылки на PLAYTEST

**Reviewer — PASS** по `83e3bf211b453bdf886e5b902fa24a9569a6a2ac..19092fff42f71528870dbac77d28717bedfcb901`, дерево `72a2f0e52cb948fae6192b9e61aee81885b807a7`. Блокирующих замечаний нет.

1. Тест контракта отчётов импортирует модуль из каталога `scripts` этого рабочего дерева. В изолированном Python прошли все шесть проверок. Утверждения теста не изменились.
2. У внешних ссылок теперь разные базовые имена, поэтому Windows различает файлы. Оба пути остаются в одном событии. Две адресные проверки подтвердили ожидаемый `PROVENANCE_WORKTREE_MODIFIED` при изменении каждого файла с расширениями `.JSON` и `.json` в отдельных временных репозиториях.
3. В JSON изменён только `coordination.playtest_observations.PLAYTEST.source_head`. Полный SHA `6a59b081871470fff2ac74dc0f7d7c5e9125d025` совпал с локальной веткой `codex/playtest-durable-r2`. В плане изменён только сокращённый SHA. Код Harness, правила и условия приёмки не затронуты.

Выполнены `git rev-parse`, `git diff --check`, `git diff`, `git diff --exit-code` для `scripts` и `config/control/harness`, `git show`, `python -B -` для сравнения JSON и текста плана. В Windows запущены `python -I -B tests/harness/test_optional_evidence_sink_contract.py -v` и `python -I -B tests/harness/test_scheduler_policy_provenance.py -v CurrentBundlePolicyProvenanceTests.test_uppercase_external_json_reference_uses_same_fence_as_consumer CurrentBundlePolicyProvenanceTests.test_external_event_json_reference_is_exact_byte_fenced`. Итог 8 из 8. Полный набор и игровая проверка в этот разбор не входили.
