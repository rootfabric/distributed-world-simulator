# Независимая проверка холма · HIGH

## FAIL · a3c9b83a96bab8d6974a39527692438a1ce5a47a

База по `git merge-base` — `495063d41ab8953be4c69504b573d72bcea2458b`. В момент проверки `git diff HEAD` пуст. Область проверки задана в [поручении](../../docs/testing/EARTH_COLLAPSE_HILL_RU.md).

Независимо выполнено в импортированной рабочей копии Windows, Godot 4.7.1 double a13da4feb.

```powershell
& 'C:/Godot/godot/bin/godot.windows.editor.double.x86_64.console.exe' --headless --path . --log-file artifacts/hill/verifier.log --script res://tests/runtime/test_earth_hill.gd
```

PASS, код 0. Вывод `reload, replica, mass and gravity checked, failed=false`. Проверены шесть входов, две точки стыка, обрушения в камерах 1–4 (22, 20, 24, 22 глыбы), трамбовка в пятой (1335,9375 кг), последовательный подкоп в шестой (13 и 18 глыб), баланс материала, загрузка снимка новой репликой, восстановление из файла, четыре режима гравитации и сброс. Сетевое переподключение отдельного процесса этот тест не воспроизводит.

Проверен журнал исполнителя `artifacts/hill/pair3.log` для `python tools/earth_mvp.py --test-hill`, SHA-256 `566F4B6E8003DC5C3C1E6D409C96B569A35A02D2F026846567FBDB34BFE0E838`. В `artifacts/earth-pair-e0148e971c/spatial/events.jsonl` зарегистрированы M3 24592, A 1696 и B 11708. Клиенты 14752 и 18744 согласовали ревизии 0–10. Сервер сообщает `fragments=14 contacts=238 rock_contacts=105`. В ревизиях 3–5 зафиксировано 36 трещин, в седьмой 38 уплотнённых ячеек. После копки и засыпки сброс вернул исходный хеш геометрии.

Сценарий прервался в `tools/earth_hill_trial.py:82` с `RuntimeError: ('b', 'command.execute', 'RESET_DENIED')`. Отказ в смене гравитации игроку B ожидаем. Обёртка `tools/earth_mvp_trial.py:18` выбрасывает исключение до чтения поля `success`. Требуется проверить конкретный отказ и повторить сетевой сценарий до ревизии 14 и `EARTH_HILL PASS` на исправленном SHA.
