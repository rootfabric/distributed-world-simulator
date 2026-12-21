# Земля · сетевая выемка породы лопатой

Задание владельца от 21 декабря 2026 в codex/earth-mvp-r1 от 2e1b03cd9.
Основной срез 2f24e415d, реестр 82. Источник — codex/earth-surface-cave-r1
a9fc7dc7bc30c65b2f1912d0a3e8eb2aa13c71c2. Локальный кандидат, HIGH.
Продолжение испытаний Earth MVP без слияния и изменения контрольных полномочий.

* DIG-RENDER. Удаление исходной поверхности Земли на отредактированных плитках,
  отрисовка в scripts/world/earth и scripts/research/earth_flight.
* DIG-SHOVEL. Анимация действующей лопаты в scripts/characters и tests/characters.
* DIG-NET. Объёмное поле из scripts/research/surface_cave и его интеграция в
  scripts/world/earth, scripts/runtime/networked_gameplay, scripts/app, scripts/actors/earth.
  Проверка владения лопатой на M3, передача изменений, движение и проекция игроков.
* Проверка в tools, tests и validation/earth-mvp-r1. Два клиента, неподвижная камера
  свидетеля до и после копки, смена глубины и опоры, совпадение поля и треугольников,
  выход и возврат, запрет копки из F3, регрессия построек и перемещения.
  Проверять именно замороженную реализацию. Возобновление по SHA и artifacts/dig.log.
