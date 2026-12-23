# Поздний пакет при выходе · Verifier HIGH

**PASS** на `90dc95a5fd84965a00f17ecdab8f56fe74042196` относительно `c2f87a4c755f90f3a59d7d24de24dd2959ee85ac`. До и после проверки `git diff HEAD` пуст.

Независимый запуск Windows в Godot 4.7.1 double a13da4feb с `--headless --path . --script res://tests/runtime/test_earth_hill.gd` завершился с кодом 0 и `failed=false`. В выводе и журнале нет `SCRIPT ERROR`, `ERROR:` и `FAILED`. В [тесте](../../tests/runtime/test_earth_hill.gd) после освобождения корня сцены реплики получен пакет `hill_motion`. Положение последнего из 14 фрагментов обновилось на 1 м вниз. Проверка моделирует позднюю доставку внутри процесса. Сетевое завершение игры отдельно не запускал.

Журнал `artifacts/hill/leave-verifier.log`, SHA-256 `E591E954CB3F229E0A44B3BEB5904204C3ABD7B146F3993987FB88868301D721`.
