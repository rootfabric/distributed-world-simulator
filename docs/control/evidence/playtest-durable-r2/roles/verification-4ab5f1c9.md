# PLAYTEST-DURABLE-R2. Независимая проверка Verifier

**PASS для трёх указанных скриптов** на `4ab5f1c9ed26461a13423c7dd81b34a2842f80f9` (дерево `08e897088821f71ca0db5a1f549ddc631de3c558`). Подтверждён общий предок с #881 `8b38cb3f5bd9cbbf37d450b224b10783bfec973a`. Проверка `git diff --check` от базы прошла. До и после запуска отслеживаемые файлы чисты. Исходные 398 неотслеживаемых файлов `.gd.uid` от импорта остались без изменения списка. Проверены завершённый импорт в `artifacts/runtime/durable-check/import.log` и наличие `.godot/uid_cache.bin`.

Windows, Godot `4.7.1.stable.double.custom_build.a13da4feb`. Все три последовательных запуска вернули код 0, в каждом журнале есть PASS, stderr пуст. На каждую проверку выделен свой каталог.

| Скрипт в tests/runtime | Число проверок | Результат |
| --- | ---: | --- |
| test_playtest_r2_construction_durable_ack.gd | 49 | Успех, повтор без второго списания, конфликт, отказ записи, потеря подтверждения, проверка подмены и восстановление после повторного открытия хранилища |
| test_playtest_r1_mining_durable_ack.gd | 57 | Успех, сбой отправки, повтор, устаревшие сеанс и эпоха, отказ записи |
| test_v0_p4_post_commit_publication_fallback.gd | 60 | Обычная публикация, подавление повтора, запасная отправка снимков предметов и строительства двум получателям |

## Независимая сверка данных

Отдельно разобрал восемь `authoritative-checkpoint.json` по полям инвентаря игрока `b`, журнала добычи, результата строительства, M0 и прогресса стройки. Руда в мире исключена. При успешной добыче и отказе отправки у игрока по 1 единице и одной операции добычи. При устаревших сеансе или эпохе и при отказе записи добычи в инвентаре 0, операция отсутствует. После отказа записи стройки осталось 3 единицы, записи стройки нет. При успехе и потере подтверждения осталось по 1 единице из 3, в обоих случаях одна операция M0, тот же идентификатор в завершённой стадии фундамента и успешный результат `operation/test/build`. На копиях в памяти проверка Verifier обнаружила удаление записи M0, удаление результата и возврат остатка к 3. Это контроль метода сверки. Проверку реакции игрового кода на подмену контрольной суммы содержит первый скрипт.

## Команды и воспроизведение

В уже импортированной рабочей копии `C:/distributed-world-simulator/worktrees/codex-playtest-durable-r2` выполнены следующие команды. Для повтора создаётся новый каталог. Журналы данного запуска и состояния M6 находятся в `artifacts/v4ab5-1d77f910/`.

```powershell
$GodotBin = "C:/Godot/godot/bin/godot.windows.editor.double.x86_64.console.exe"
$ProjectDir = (Get-Location).Path
$env:BREAKPOINT_RUNTIME_DISABLED = "1"
& $GodotBin --version
$LogDir = Join-Path $ProjectDir ("artifacts/v4ab5-" + [Guid]::NewGuid().ToString("N").Substring(0,8))
New-Item -ItemType Directory -Path $LogDir | Out-Null
foreach ($t in @("test_playtest_r2_construction_durable_ack","test_playtest_r1_mining_durable_ack","test_v0_p4_post_commit_publication_fallback")) {
    $env:DWS_TEST_ARTIFACT_ROOT = Join-Path $LogDir $t
    New-Item -ItemType Directory -Path $env:DWS_TEST_ARTIFACT_ROOT | Out-Null
    $log = Join-Path $LogDir "$t.log"
    & $GodotBin --headless --path $ProjectDir --log-file $log --script "res://tests/runtime/$t.gd" > "$log.stdout" 2> "$log.stderr"
    "$t exit=$LASTEXITCODE"
    Get-Content -LiteralPath $log
}
```

## Границы

В неизменённой с #881 обёртке `RUN_V0_P4_POST_COMMIT_PUBLICATION_FALLBACK.ps1` явно задано ожидание 54 проверок. Фактическая строка PASS содержит 60. Обёртку целиком не запускал. Проверены указанные скрипты с локальным хранилищем и имитацией транспортных сбоев. Аварийное завершение процесса, отдельные клиенты, тяжёлый многопроцессный MVP8, приёмка V0 и решение о слиянии за рамками этого заключения.

После исполнения скриптов и проверки артефактов рабочая ветка перешла на `87746fb926789a990f8e22538a7fff0bd8976b90`. Настоящий результат привязан только к `4ab5f1c9`.
