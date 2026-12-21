<!-- DEV-FLOW-2026-10-28-R1 -->
## Действующее обновление процесса — 28 октября 2026

Применяйте `docs/plans/DEVELOPMENT_FLOW_OPTIMIZATION_RU.md` и
`config/control/harness/development-flow-policy.v1.json`: один независимый
содержательный разбор LOW/MEDIUM с повторным использованием достоверного CI;
усиленные HIGH/CRITICAL и явные execution-требования сохраняются. Ремонт
проверяется по изменённой области, новые улучшения не расширяют приёмку молча.
NET: малые p99 отклонения неблокирующие; приоритет N3. ECO: R2F и backlog;
FABRIC: интеграция проверенных ремонтов; ENGINE48: пригодный Linux executor.
Прежние FAIL, Work Orders, source SHA и запреты на продуктовый merge не отменены.
<!-- /DEV-FLOW-2026-10-28-R1 -->

# Дорожная карта бесшовного распределённого мира PlanetSimulator

## Текущий приоритет — ядро бесшовности

Игровую линию продолжаем от [принятого Playtest R1](../control/PLAYTEST_R1_BASELINE_ACCEPTED_20261031_RU.md).
В первую очередь проверяем единственного владельца участка, непрерывность команд
обоих игроков и сохранение состояния при переходе, возврате и отказе сервера.

1. [Полигон динамических участков](../../validation/spatial-lab/README.md)
   переносит работающую область с A на C и обратно при действующем B.
   [Автоматический режим](../../validation/spatial-lab/AUTO_RU.md) принимает
   решение по времени симуляции. Для проверки сравниваем состояние мира и
   квитанции команд с неизменным распределением на двух и трёх серверах.
2. Следующая проверка в игровой линии — повторить переход с реальными
   персонажами Playtest, предметом и постройкой через штатный шлюз, включая
   восстановление владельца. Сверить видимость у обоих клиентов и задержку ввода.
3. [Несколько участков и вложенность](../plans/DYNAMIC_SPATIAL_AUTHORITY_RU.md)
   потребуют проверки физических связей на границе и возврата родителя
   при активной дочерней области.

Полигон запускается отдельно на одной машине. Обычный запуск игры его не включает.
Замеры полигона не закрывают приёмку N3, многомашинные испытания и проверку #815.

## Исторический план после A2

Исходная последовательность этапов — M1–M6 → A3, затем B1/B2 и N3–N6.
Ниже сохранён срез на момент составления плана.

<!-- PLANET-ZONE-SEAM-R1 2026-11-22 -->
Планетарный зонный сценарий (r1): ветка feature/planet-zone-seam-r1 (HEAD 2fc059380,
база Playtest R1 3b634cea), runner RUN_PLANET_ZONE_SEAM.ps1 (57/57 PASS, быстрый и
Observe-прогоны). Сервер A = вся вселенная, сервер B = участок поверхности Земли
[0,100] м со спавном (x=50); 4 пересечения границы B→A→B→A→B за одну сессию без
реконнектов, пауза pivot p50 ≈ 55 мс. Предметы по обе стороны границы остаются
home-authority состоянием и не переносятся с игроком; клиент видит только предметы
текущего владельца (видимое проявление payload-гэпа). Подробности:
docs/network/PLANET_ZONE_SEAM_REPORT_RU.md. Тестовый контур SM1 перенесён на эту
базу (RUN_SEAMLESS_TRANSFER_SUITE.ps1 4/4 PASS на fb8c9bfbd).
<!-- /PLANET-ZONE-SEAM-R1 -->

```text
runtime accepted: v16.9.3-runtime-h3-dedicated-multiplayer
architecture accepted: v16.9.4-architecture-a2-networked-gameplay
roadmap candidate: v16.9.5-roadmap-single-server-multiplayer-first
status: FULL SINGLE-SERVER MULTIPLAYER FIRST
next gate: M1 unified gameplay core
```

N0–S1, H1–H3 и A2 приняты. M1–M6 должны превратить доказанные fixtures в единый production single-server graphical multiplayer; A3 фиксирует результат перед B1/B2 и server mesh.

## Целевая архитектура

```text
Graphical clients
  ↓ commands / snapshots / deltas
ClientRuntime + ClientReplicaStore
  ↓ route
Region Authority — single writer
  ↕ repository + transactional outbox
  ↕ jobs / mutation proposals
Simulation Workers
  ↕ B0 semantic ports
NATS Core / JetStream adapters
  ↕
World Directory and other authorities
```

Топология может быть одним процессом, отдельными localhost processes или cluster deployment. Domain/gameplay contracts не должны меняться при смене topology.

## Утверждённые этапы

### Принятый foundation

```text
N0  network contracts                         accepted
N1  one authority + client vertical slice    accepted
N2  multi-process harness                    accepted
R3.1 persistence/recovery                    accepted
A0  distributed runtime architecture         accepted
H0  listen-host foundation                   accepted
A1  generic aggregates                       accepted
S0  cells/scopes/shards                      accepted
T1  multi-peer transport                     accepted
B0  semantic message-bus ports               accepted
M0  aggregate transactions/outbox            accepted
S1  compute jobs/proposals                    accepted
```

### H1 — Playable listen-host

Основной graphical gameplay запускается как embedded authority + separate client runtime. Movement, inventory, containers и world interactions идут через command/result/delta.

### H2 — Dedicated server + 1 graphical client

Тот же client подключается к отдельному headless server, переживает reconnect и получает восстановленное committed state.

### H3 — Dedicated server + 2 graphical clients

Два полноценных клиента видят друг друга, имеют разные player identities и безопасно конкурируют за один authoritative объект.

### A2 — Networked gameplay architecture checkpoint

После H3 фиксируются доказанные Player Aggregate, session, movement, permission, contention, reconnect и relevance contracts. Это обязательный gate перед broker/server-mesh track.

### B1/B2 — NATS Core и JetStream

Сначала discovery/request-reply/health, затем durable jobs/events, outbox publisher и inbox/dedup.

### P0/D1 — Population Field и remote worker MVP

Первый сложный distributed simulation experiment поверх S1 и B2.

### N3 — World Directory + 2 authorities

Два server authority регистрируются и получают разные shard leases. Directory выдаёт transport-neutral routes.

### N4 — Generic object handoff

Aggregate передаётся A → B без изменения identity и без двух одновременных writers.

### N5 — Seamless player handoff

Клиент заранее открывает warm route к B. Input sequence, UI и player state продолжаются без загрузочного экрана.

### N6 — Ghosts и interest management

Read-only overlap replicas обеспечивают визуальную непрерывность и ограничивают bandwidth.

## Практические вехи

```text
H1: игру можно запустить как host
H2: игру можно запустить на отдельном server для одного игрока
H3: на одном dedicated server играют минимум два graphical clients
N3: мир обслуживают минимум два authority servers
N4: объект безопасно переходит между servers
N5: игрок переходит между servers без reconnect screen
N6: граница regions визуально скрыта ghosts/interest streaming
```

## Главный acceptance каждого шага

```text
one observable user result
+ strict contracts
+ negative/bypass tests
+ real process scenario
+ restart/replay where applicable
+ full network/world regression
+ no alternate gameplay path
```

## Неподвижные правила

- single writer per aggregate;
- stable identity independent of process;
- authority epoch fencing;
- client replica independent of server object graph;
- presentation never becomes canonical state;
- worker proposals instead of direct mutation;
- adapter-independent domain/gameplay;
- explicit shard/route ownership;
- handoff never creates two active writers;
- topology changes do not fork gameplay semantics.

Полный ближайший план: [`../plans/PLAYABLE_NETWORK_MILESTONES_RU.md`](../plans/PLAYABLE_NETWORK_MILESTONES_RU.md).
