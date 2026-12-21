# PLAYTEST-DURABLE-R2. Повторная проверка Verifier

**PASS в указанной области**. Проверен `e19c833df5304f90d7eb3b025f8cafbb2d2623a2`, дерево `8f811262e0ed9217d1e06cd13272251739e4c502`, изменения от `4ab5f1c9ed26461a13423c7dd81b34a2842f80f9`. До и после запуска отслеживаемые файлы без правок, `git diff --check` прошёл. В ранее импортированной рабочей копии уже было 399 неотслеживаемых файлов Godot `.gd.uid`.

| Скрипт | Проверено |
| --- | --- |
| test_playtest_r2_construction_durable_ack.gd | 60 проверок. Включены отказ записи, повтор при новой сессии, чужой ID, конфликт с добычей и предметами |
| test_playtest_r2_wire_roundtrip.gd | 1 204 координаты через кодек Frame, проверка принятого пакета и отказ после подмены значения |
| test_v0_p3_m6_resource_replay_outbox.gd | 22 проверки восстановления и повтора добычи |
| test_playtest_r1_mining_durable_ack.gd | 57 проверок подтверждения добычи и отказов |
| probe.gd | 35 проверок независимого сценария повторной потери подтверждения |

Все пять запусков вернули 0. В журналах нет сообщений об ошибках или предупреждениях. Godot `4.7.1.stable.double.custom_build.a13da4feb` на Windows. Каталог локальных журналов, снимков и временного проверочного скрипта — `artifacts/ve19c-8e142f64/`.

## Дополнительный сценарий и сверка диска

Временный скрипт Verifier наследует тест строительства и использует его подготовку мира и имитацию отказа доставки. Перед строительством каждый из трёх ранее занятых ID операций добычи, экипировки и входа возвращает `OPERATION_REPLAY_CONFLICT`. Остаток руды и состояние стройки не меняются. Затем подтверждение реальной стройки теряется. После повторного открытия M6 устаревшее соединение отклоняется с `STALE_TRANSPORT_SESSION`, изменённая команда с тем же ID — с `OPERATION_REPLAY_CONFLICT`. При новой сессии ещё одна отправка подтверждения принудительно срывается. Два последующих запроса возвращают одинаковые квитанции правильной операции. Дополнительных публикаций и списаний нет.

Отдельно проверены четыре `authoritative-checkpoint.json` строительства. После отказа записи у игрока остались 3 единицы руды и отсутствует квитанция стройки. В нормальном случае и обоих сценариях потери подтверждения осталась 1 единица, сохранены ровно одна операция M0 и одна завершённая стадия фундамента. ID команды и её контрольная сумма в журнале совпадают с единственной терминальной записью шлюза. Записи под альтернативным ID нет.

## Команды

Из корня проверенной рабочей копии. При повторном запуске используется новый каталог. Последняя команда требует локальный временный `probe.gd` из данного прогона.

```powershell
$GodotBin = "C:/Godot/godot/bin/godot.windows.editor.double.x86_64.console.exe"
$ProjectDir = (Get-Location).Path
$env:BREAKPOINT_RUNTIME_DISABLED = "1"
& $GodotBin --version
$LogDir = Join-Path $ProjectDir ("artifacts/ve19c-" + [Guid]::NewGuid().ToString("N").Substring(0,8))
New-Item -ItemType Directory -Path $LogDir | Out-Null
foreach ($t in @("test_playtest_r2_construction_durable_ack","test_playtest_r2_wire_roundtrip","test_v0_p3_m6_resource_replay_outbox","test_playtest_r1_mining_durable_ack")) {
    $env:DWS_TEST_ARTIFACT_ROOT = Join-Path $LogDir $t
    New-Item -ItemType Directory -Path $env:DWS_TEST_ARTIFACT_ROOT | Out-Null
    $log = Join-Path $LogDir "$t.log"
    & $GodotBin --headless --path $ProjectDir --log-file $log --script "res://tests/runtime/$t.gd" > "$log.stdout" 2> "$log.stderr"
    "$t exit=$LASTEXITCODE"
    Get-Content -LiteralPath $log -Tail 1
}
$env:DWS_TEST_ARTIFACT_ROOT = Join-Path $LogDir 'probe'
New-Item -ItemType Directory -Path $env:DWS_TEST_ARTIFACT_ROOT | Out-Null
& $GodotBin --headless --path $ProjectDir --log-file (Join-Path $LogDir 'probe.log') --script (Join-Path $ProjectDir 'artifacts/ve19c-8e142f64/probe.gd')
```

Проверка ограничена сценариями в одном процессе с реальным хранилищем M6 и локальным кодеком. Передача по ENet между отдельными процессами, многопроцессный MVP8, продуктовая приёмка и слияние остаются вне вердикта.
