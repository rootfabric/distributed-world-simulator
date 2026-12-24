# Повторная независимая проверка EARTH-WORKSHOP-R5

**Verifier · PASS по исправлению навесного пола** на `ee2f8e16623b6e6721cebb264186bfcb3755b88a`, дерево `4b2d2ad67ab88f5b2294e7f5de2568b5db3ad261`. Ветка `codex/construction-workshop`, база [поручения R5](../../docs/testing/EARTH_MOUNT5_RU.md) `6f57437d0112b26b3162406b269dd09c5175e731`, риск HIGH. [Прежний FAIL](verify-30a830ff6.md) остаётся в силе для `30a830ff66c4dec2c9b3e16db4ac72e92b3a374d`.

## Что изменилось

У приподнятого пола с родителем верхняя грань теперь проходит через `Snap.mount`. Исключение для земли применяется к плитам с `parent == 0`. Сдвиг силуэта на 2 см также ограничен наземными плитами.

В журнале до ремонта `artifacts/mount5-floor-before.log` совпали записанный ранее SHA-256 и единственный сбой `raised floor supports cube` из 168 проверок. На исправленной версии тест ставит пол на фасад дома −2, находит его верхнюю грань лучом и проверяет высоту куба и положительный ID плиты в проекции. Сервер принимает установку, затем удаление куба и плиты по очереди. Проверка прошла. Отдельный сценарий потери опоры на фасаде удалил две зависимые детали, оставил 28 остальных, увеличил ревизию на единицу и очистил отмену. Реплика перестала находить опору, сервер отклонил повторный монтаж на неё.

## Собственные запуски

На Windows в рабочей копии `construction-workshop` запустил Godot `4.7.1.stable.double.custom_build.a13da4feb` из `C:/Godot/godot/bin/godot.windows.editor.double.x86_64.console.exe` с `BREAKPOINT_RUNTIME_DISABLED=1` и аргументами `--headless --path . --log-file artifacts/<журнал> --quit-after 500 --script tests/runtime/<тест>`. Все пять процессов завершились с кодом 0, всего **792 проверки без ошибок и пропусков**. До и после MOUNT5 отслеживаемые файлы совпадали с HEAD. При повторе четырёх регрессий изменялось только описание R5. Сравнение `scripts`, `tests` и `tools` с указанным SHA пустое. SHA-256 журналов совпали с соответствующими `mount5-final-*.log` исполнителя.

| Тест | Проверок | Журнал в artifacts | SHA-256 |
| --- | ---: | --- | --- |
| test_earth_workshop_mount5.gd | 168 | mount5-reverify.log | `675aff89b041b33c4999ea1b2789093ea00cc227ad11eb3ca95cb1ebd656200c` |
| test_earth_workshop_build2.gd | 173 | mount5-reverify-build2.log | `ec5d5ced5d7d3976d17f6e6031508a87e2e3432e354eb6d06ec81aa727b67edf` |
| test_earth_workshop_editor3.gd | 183 | mount5-reverify-editor3.log | `1a2f9880718ad534236e03dfdc5768d2dfe68a624cb1334f25d6a05082f6beb3` |
| test_earth_workshop.gd | 198 | mount5-reverify-legacy.log | `dae830f09988adb0b10d586ee37524e557615dfd5c43b48562b75796695f8c2d` |
| test_earth_workshop_mesh4.gd | 70 | mount5-reverify-mesh4.log | `86c96b0cc7316b9b46900a46eb73579357c42d7176f257a1793585db06f20c60` |

## Сверка парных сценариев LIVE.2

Проверил предоставленные журналы и JSON обоих локальных запусков `tools/earth_workshop_trial.py` по коду сценария. В обоих JSON записан проверенный SHA. В `runtime.log` сервера и двух клиентов каждого запуска и в журналах регионов A и B признаков аварии или ошибок нет. Исполнитель сообщил код 0 общей сессии PowerShell. Отдельный код первого процесса Python не сохранён. Графические клиенты самостоятельно не запускал.

- В `--mounts` зафиксирован `MOUNTS_PASS`. Клиенты согласовали шесть зданий и строки мастерской после каждого из восьми действий. Табло 29 из 11 элементов закрепилось на доме −2, выключатель 30 на табло. Удаление занятой опоры отклонено без изменения ревизии 2. Снятие и возврат узла восстановили обе строки. После удаления 30 и 29 исходный состав восстановлен на ревизии 6.
- Обычный сценарий дал `WORKSHOP_PASS`, 34 действия до ревизии 21. Навесной пол с кубом и разрушение опоры проверены отдельно в headless. Парные прогоны подтверждают репликацию, снятие и возврат узла с табло.

| Артефакт в artifacts | SHA-256 |
| --- | --- |
| mount5-final-pair.txt | `55f428634c04eda0a052a86d2e38635712a1f31290f90124fe6e170677171ed2` |
| earth-pair-8e567194ac/mounts.json | `ac05ce5a7a1e5156b70d85c37788a1355192bb36428ea7c2e4532d03a306bf35` |
| mount5-final-regression.txt | `c509e4dcad2b2e4daceabfcbafa7d8a10fc38483c4b993fa75e68d8685b02b46` |
| earth-pair-43edb7dea5/workshop.json | `620fa1bbafa5be525fe25b48647bbefc9678e581cb4ea5bf170ef71e87191569` |
| earth-pair-8e567194ac/a/runtime.log | `69ef77f7bf05c06bdc29f3469cf9c95ce643f08b4061181f1b6890c996be9874` |
| earth-pair-8e567194ac/b/runtime.log | `1dbb7d2980a2021f2774b6d7d7e95d106a6235bc2f06f62c8cf5f3e5ea136bca` |
| earth-pair-8e567194ac/server/runtime.log | `66c1df9d36c0655162af42d9cbb30b655e207e984cd6beb8b369768f21589ffa` |
| earth-pair-43edb7dea5/a/runtime.log | `d7e3f3c568ed9b541e7974147e3609f9b069a361839e00b1f5df01e6650c705a` |
| earth-pair-43edb7dea5/b/runtime.log | `bb57b53b059a0cde68b4fc5a0243dab8cb396c191b6d67135b009a10f0bb7b35` |
| earth-pair-43edb7dea5/server/runtime.log | `7887832416a74fbf9bf02f740b436427ed223b1e3a8e150090198a21de813931` |
| earth-pair-{8e567194ac,43edb7dea5}/spatial/{A,B}-1.log (все четыре) | `7e13b74061328cb38002de86c89b160a49fe4d3df65f763fc0d8c691893803c2` |
