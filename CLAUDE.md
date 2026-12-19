# OWA Widget

Этот файл содержит краткий контекст. Полные агентские правила находятся в `AGENTS.md`.

## Где смотреть правила

- Основной source of truth для агентов: `AGENTS.md`.
- При расхождении между этим файлом и `AGENTS.md` следуй `AGENTS.md`.

## Краткий контекст проекта

OWAWidget — macOS menu bar приложение на Swift 6 и SwiftUI для показа ближайших встреч Exchange / OWA и быстрого перехода в звонок.

Ключевые директории:

- `OWAWidget/Services/` — сервисы состояния, синхронизации, уведомлений и keychain.
- `OWAWidget/Providers/` — календарные провайдеры (OWA и будущие интеграции).
- `OWAWidget/Views/` — SwiftUI интерфейс popover и настроек; `Views/Mail/` — окно почты и окно ответа; `Views/RichText/` — редактор с форматированием (письмо и повестка встречи).
- `OWAWidget/MCP/`, `OWAWidgetMCPBridge/`, `OWAWidgetMCPShared/` — MCP-сервер для AI-ассистентов и stdio-мост к нему. Мутирующие инструменты, каждый за своей настройкой (по умолчанию выключены): `create_meeting`, `cancel_meeting`, `respond_to_meeting` и `prepare_mail` подтверждаются в окне приложения (`prepare_mail` прикладывает файлы по `attachment_id` или по `path` с Mac — последнее за отдельной настройкой, панель показывает и открывает каждый файл); `set_mail_read`, `move_mail` и `set_mail_flag` ничего не отправляют, обратимы и окна не показывают. Остальное только читает календарь, адресную книгу и почту (вложения — `get_mail_attachment`, за своей настройкой, по умолчанию выключенной).

## Базовые команды

```bash
make build
make run
swift build
```

Xcode-проекта нет. Для работы в Xcode открывай пакет: `open Package.swift`.

## Ограничения агентов

- Никогда не используй `isolation: "worktree"` при вызове Agent tool. Worktree изоляция запрещена.
- Релиз собирается и публикуется **только локально** (`make release-package` + `gh release create`). Релизного GitHub Actions workflow в репозитории нет, и заводить его не нужно. Подробности — в `AGENTS.md`, раздел «Релизный процесс».
