# Независимый Verifier. PLAYTEST-DURABLE-R2 и HARNESS-PLAYTEST-R3

**PASS по двум запрошенным дельтам.** Сверены SHA, деревья и предки в локальном Git. В обеих копиях `git diff --check` прошёл, отслеживаемые файлы чисты. В игровом каталоге до запуска уже было 399 неотслеживаемых файлов `.gd.uid` после импорта. Их список не изменился.

| Предмет | Исходная версия | Проверенная версия | Дерево |
| --- | --- | --- | --- |
| Игровой | `e19c833df5304f90d7eb3b025f8cafbb2d2623a2` | `86d8063ca394b56bac485918f43e04f52a23373a` | `08afbd64c8bc134884ea8d791842bbf35c8f7bb2` |
| Harness | `f52070f767d88ba59a30c6dbd32858ea78f6adaa` | `83e3bf211b453bdf886e5b902fa24a9569a6a2ac` | `0d0ec1cd2f9fc38981354c43687a6e2b714fd316` |

## Игровая проверка

Windows, Godot `4.7.1.stable.double.custom_build.a13da4feb`. Три последовательных запуска завершились с кодом 0. Ошибок и предупреждений в журналах нет. Локальные файлы — `artifacts/v86d8-660e7c20/`.

* Строительство прошло 65 проверок. После повторного открытия хранилища с отключённым строительством попытка добычи с занятым ID постройки возвращает `OPERATION_REPLAY_CONFLICT`. Сервер сохраняет работоспособность.
* Передача через кодек прошла для 1 204 координат. Отправка неподготовленного пакета отклонена с `MVP3_PACKET_NOT_SEALED`, изменённое после получения значение не прошло проверку.
* Нативный тест публикации и запасной отправки снимков P4 прошёл 60 проверок. Строка PASS совпадает с обновлённым ожиданием в `RUN_V0_P4_POST_COMMIT_PUBLICATION_FALLBACK.ps1`. Полная обёртка с другими сценариями не запускалась.

Дополнительно разобраны три `authoritative-checkpoint.json`. В штатном случае после входа с отключённым строительством и в случае потери подтверждения осталась 1 единица руды игрока, по одной записи M0 и одной завершённой стадии фундамента. ID и контрольная сумма команды в квитанции совпали с терминальной записью шлюза. При отказе записи остались 3 единицы и отсутствует квитанция стройки. Во всех трёх случаях ровно одна операция добычи, альтернативный ID строительства в журнале отсутствует.

Команды для повтора из импортированной копии `codex-playtest-durable-r2` создают отдельные каталоги.

```powershell
$GodotBin = "C:/Godot/godot/bin/godot.windows.editor.double.x86_64.console.exe"
$ProjectDir = (Get-Location).Path
$env:BREAKPOINT_RUNTIME_DISABLED = "1"
$LogDir = Join-Path $ProjectDir ("artifacts/v86d8-" + [Guid]::NewGuid().ToString("N").Substring(0,8))
New-Item -ItemType Directory -Path $LogDir | Out-Null
foreach ($t in @("test_playtest_r2_construction_durable_ack","test_playtest_r2_wire_roundtrip","test_v0_p4_post_commit_publication_fallback")) {
    $env:DWS_TEST_ARTIFACT_ROOT = Join-Path $LogDir $t
    New-Item -ItemType Directory -Path $env:DWS_TEST_ARTIFACT_ROOT | Out-Null
    $log = Join-Path $LogDir "$t.log"
    & $GodotBin --headless --path $ProjectDir --log-file $log --script "res://tests/runtime/$t.gd" > "$log.stdout" 2> "$log.stderr"
    "$t exit=$LASTEXITCODE"
    Get-Content -LiteralPath $log -Tail 1
}
```

## Сверка карты

В `codex-harness-playtest-r3` выполнены следующие команды.

```powershell
$env:PYTHONPATH = (Resolve-Path scripts).Path
python -B -m unittest discover -s tests/harness -p 'test_playtest_reconciliation.py' -v
pwsh -NoProfile -File ./CONTROL_DEVELOPMENT.ps1 -Drive
pwsh -NoProfile -File ./CONTROL_DEVELOPMENT.ps1 -CheckConsistency -Candidate
pwsh -NoProfile -File ./CONTROL_DEVELOPMENT.ps1 -Overview -Candidate
```

Четыре теста прошли. Все три команды Harness вернули 0 и JSON, соответствующий схеме. Оба режима карты показывают редакцию 83 и точный игровой SHA, возвращают `CANDIDATE_NON_AUTHORIZING` и 11 замечаний. Единственная правка данных реестра от предыдущего среза — `PLAYTEST.source_head`. Для PLAYTEST, FABRIC, ECO и VOXELS полные SHA совпали с локальными ветками, сокращения в плане совпали с ними. Повторно сверены три указателя и объекты паспортов T, CH и DOCTRINE.

Дополнительный опыт с пещерой в документе закреплён на существующем `219e4a0a0887ee054076182cf619bbe7bfd44e14`. Ветка `codex/earth-cave-durable-r2` с тех пор продвинулась на один коммит до `1f29532d5ac940f542fa8610d2273af75049f344`. Результат опыта относится только к указанному в плане срезу.

`-Drive` сохраняет 16 незакрытых условий, четыре блокировки, пустые обновления журнала и запрет исполнения. Сверены готовые отчёты `artifacts/projection/` для данного кандидата. PC0 и направленный аудит в проекции YELLOW, G и ECO остаются RED. На каноническом `e3e9a3b98845a936e42826910f8162e6ec5df2e4` оба отчёта RED.

Вердикт ограничен перечисленными тестами и сверками. Многопроцессный MVP8 выполняется отдельно родительской сессией. Его результат, приёмка V0 и слияние сюда не входят.
