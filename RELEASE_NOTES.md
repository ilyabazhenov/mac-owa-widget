## v1.0.68 - 2026-12-21

### RU

#### Почта

- **Вложения в письмах.** Файлы прикладываются кнопкой «Прикрепить», сочетанием ⇧⌘A или перетаскиванием в окно письма, один файл до 25 МБ, всего до 36 МБ на письмо. Картинка, брошенная в текст, по-прежнему встаёт в текст.
- **Пересылка без лишних файлов.** Вложения пересылаемого письма видны списком: любое можно убрать и вернуть. Если приложение не сможет надёжно найти убранный файл на сервере, письмо не уйдёт, и вы увидите ошибку.

#### Встречи

- **Свободно ли время.** У новой или перенесённой встречи в панели приглашений сказано, свободно ли это время или с чем оно пересекается, а у серии — в скольких повторениях. Встречи на весь день, отклонённые, отменённые и календари только для чтения не считаются.
- **Отменённые встречи можно удалить.** В календарях Exchange — из панели приглашений, из карточки, корзиной при наведении или из контекстного меню, по одной или все разом. Писем никто не получит, а встреча попадёт в «Удалённые» в почте. Серия, отменённая целиком, удаляется вся.
- **На отменённую встречу больше нельзя ответить.** Раньше кнопки ответа оставались в карточке и в письме-приглашении, и нажатие заканчивалось ошибкой Exchange.

#### MCP

- **`prepare_mail` прикладывает файлы.** В `attachments` передаётся файл из письма или встречи (`attachment_id`, нужна настройка «Давать скачивать вложения») или файл с Mac (`path`). Для файлов с Mac есть отдельная настройка «Давать прикладывать файлы с Mac», по умолчанию она выключена. Доступна только домашняя папка, без скрытых папок и `~/Library`, кроме облачных дисков и iCloud Drive.
- **Вы видите, что уходит.** Панель подтверждения показывает каждый файл, откуда он, и открывает его для просмотра. Она предупреждает о программах, о файлах, чьё расширение не совпадает с содержимым, и о файлах, уходящих за пределы организации. Новый код отказа — `attachment_refused`.
- **Пересечения в `get_changes`.** У новых приглашений и перенесённых чужих встреч есть `conflicts`. `create_meeting` и приглашения в почте считают пересечения по тем же правилам.
- **Закреплённые письма не мешают новым.** Старое закреплённое письмо обрывало `list_mail` с `since`: новых писем в ответе не было. В `get_changes` из-за него письма, вытесненные новой почтой, могли считаться удалёнными.

#### Установка

1. Скачайте `.zip`, распакуйте и перенесите `OWAWidget.app` в `/Applications`.
2. Запустите приложение — дополнительных шагов не нужно.
3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### Mail

- **Attachments in emails.** Attach files with the "Attach" button, ⇧⌘A or by dragging them into the email window, up to 25 MB per file and 36 MB per email. A picture dropped into the text still goes into the text.
- **Forward without the extra files.** The forwarded email's attachments are listed, and any of them can be removed and restored. If the app cannot reliably find a removed file on the server, the email is not sent and you see an error.

#### Meetings

- **Is the time free?** For a new or moved meeting, the invitation panel says whether the time is free or what it overlaps, and for a series, in how many occurrences. All-day, declined and cancelled meetings and read-only calendars do not count.
- **Cancelled meetings can be deleted.** In Exchange calendars: from the invitation panel, the meeting's card, the trash button on hover or the context menu, one at a time or all at once. Nobody gets an email, and the meeting goes to Deleted Items in mail. A series cancelled as a whole is deleted whole.
- **A cancelled meeting can no longer be answered.** The answer buttons used to stay in the card and in the invitation email, and pressing one ended in an Exchange error.

#### MCP

- **`prepare_mail` attaches files.** `attachments` takes a file from an email or a meeting (`attachment_id`, needs "Let assistants download attachments") or a file from the Mac (`path`). Files from the Mac have their own switch, "Allow attaching files from the Mac", off by default. Only the home folder is open, without hidden folders and `~/Library`, except cloud drives and iCloud Drive.
- **You see what goes out.** The confirmation panel shows each file and where it came from, and opens it for a look. It warns about programs, files whose extension does not match their contents, and files leaving the organization. The new refusal code is `attachment_refused`.
- **Overlaps in `get_changes`.** New invitations and other people's moved meetings carry `conflicts`. `create_meeting` and invitations in mail count overlaps by the same rules.
- **Pinned mail no longer hides new mail.** An old pinned email used to end `list_mail` with `since` early, so newer emails were missing. In `get_changes` it could make emails pushed down by new mail count as removed.

#### Installation

1. Download the `.zip`, unzip it and move `OWAWidget.app` to `/Applications`.
2. Launch the app — no extra steps needed.
3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.67 - 2026-12-15

### RU

#### В приложении

- **Вложения встреч.** Файлы, приложенные к встрече, видны в её карточке и в повестке окна почты. Клик открывает быстрый просмотр, рядом кнопка «Сохранить», а несколько файлов сразу сохраняет «Сохранить все…» в меню по правому клику. Если файлов четыре и больше, видны два и «Ещё N». В таймлайне, поиске и повестке такие встречи отмечены скрепкой.
- **Просмотр не прячется под поповером.** Быстрый просмотр и окна сохранения, открытые из поповера, показываются поверх него.
- **Копия в просмотре — только для чтения.** Это касается и вложений писем. Если открыть файл из просмотра в другой программе и изменить, сохраняйте правки в другое место: копия для просмотра временная.
- **Таймлайн.** У пересекающихся встреч строка со временем больше не сминается: время видно целиком, «Орг.» не переносится, а если места мало, пропадают имя организатора, «Орг.» и значки.

#### MCP

- **Вложения встреч.** `get_event_details` показывает файлы, приложенные к встрече, а `get_mail_attachment` их скачивает. В списках у таких встреч есть `has_attachments`.
- **Кому доступны файлы встреч.** Их открывает та же настройка «Давать скачивать вложения», что и вложения писем, доступ к почте не нужен. Если она у вас уже включена, ассистенты, которым разрешён календарь, смогут скачивать файлы встреч без нового вопроса. Выключение почты эту настройку больше не сбрасывает: вложения писем закроются, а файлы встреч останутся доступны, пока вы не выключите её саму.

#### Безопасность

- **Имена вложений без маскировки.** Из имени файла в письме или встрече убираются невидимые символы, символы смены направления текста и длинные цепочки пробелов: ими можно было выдать программу за документ.
- **Меньше риска блокировки учётной записи.** Когда сервер отверг пароль, карточка встречи и повестка больше не делают запросов к нему, пока вы не введёте пароль заново.

#### Установка

1. Скачайте `.zip`, распакуйте и перенесите `OWAWidget.app` в `/Applications`.
2. Запустите приложение — дополнительных шагов не нужно.
3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### In the app

- **Meeting attachments.** A meeting's card and the mail window's agenda list the files attached to it. A click opens Quick Look, with a "Save" button beside it, and "Save All…" in the right-click menu saves several at once. With four files or more, two are shown and the rest fold behind "N more". The timeline, search and the agenda mark such meetings with a paperclip.
- **Previews stay above the popover.** Quick Look and save dialogs opened from the popover no longer hide behind it.
- **A previewed copy is read-only.** This goes for email attachments too. If you open a file from the preview in another app and change it, save your changes somewhere else: the preview copy is temporary.
- **Timeline.** The time line of overlapping meetings no longer gets squeezed: the time stays whole, "Host" stays on one line, and when space is short the organizer's name, "Host" and the marks go.

#### MCP

- **Meeting attachments.** `get_event_details` lists the files attached to a meeting and `get_mail_attachment` downloads them. Lists mark such meetings with `has_attachments`.
- **Who can get meeting files.** The same switch as for email attachments, "Let assistants download attachments", opens them; no access to mail is needed. If you already have it on, assistants allowed to read the calendar can download meeting files without a new question. Turning mail off no longer resets this switch: email attachments close, while meeting files stay available until you turn off the switch itself.

#### Security

- **Attachment names without disguise.** File names in emails and meetings lose invisible characters, text direction controls and long runs of spaces, which could pass a program off as a document.
- **Less risk of an account lockout.** Once the server has rejected the password, a meeting's card and the agenda make no more requests to it until you enter the password again.

#### Installation

1. Download the `.zip`, unzip it and move `OWAWidget.app` to `/Applications`.
2. Launch the app — no extra steps needed.
3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.66 - 2026-12-09

### RU

#### Работа без EWS

- **Ответы на приглашения и письма работают там, где закрыт EWS.** Ответы на приглашения, отправка писем, создание и отмена встреч, цвета категорий и профили коллег теперь идут тем же путём, что и веб-OWA (`service.svc`). Раньше они шли через EWS и на серверах, где EWS закрыт, падали с «HTTP 404». EWS остался запасным путём: приложение обращается к нему, только если сервер не принял запрос, поэтому письмо или приглашение не уйдёт дважды.

#### Почта

- **Закреплённые письма — отдельным разделом.** Письма, закреплённые в OWA, собраны вверху списка под заголовком «Закреплённые». Остальные, как и раньше, идут по дням. Раньше закреплённые письма получали заголовки своих дней, и под ними обычный список начинался со второго «Сегодня». Время у закреплённого письма показано с днём («Пт 18:54»), и оно не сворачивается в группу системного отправителя.
- **Заголовки разделов не уезжают.** При прокрутке списка наверху остаётся заголовок текущего раздела («Сегодня», «Пятница, 27 ноября», «Ранее»). Верхние линии списка, письма и повестки теперь на одной высоте.
- **Вложения любого размера.** «Сохранить» и «Просмотр» в окне почты больше не отказывают файлам больше 25 МБ: вложение качается сразу на диск. Сохранённый файл открывается с обычными правами. Файл с тем же именем заменяется, только когда новый уже скачан.
- **Длинный список получателей больше не наезжает на письмо.** Раньше клик по строке «Кому» с десятками имён разворачивал её поверх блока встречи. Теперь не влезшие строки раскрывает кнопка «Показать полностью». Так же устроены объяснение ссылки и команда MCP-клиента в окне вопроса о клиенте.

#### Безопасность

- **Пароль привязан к серверу.** Пароль в связке хранится вместе с сервером, портом и логином, для которых его ввели: аккаунт, у которого кто-то поменял сервер, пароль не получит. Ничего вводить заново не нужно, кроме одного случая: если аккаунт остался ещё из очень старой сборки, где хранился в открытых настройках, пароль придётся ввести один раз.
- **Аккаунт без пароля больше не пропадает молча.** Если у аккаунта Exchange нет годного пароля, в поповере появится баннер со ссылкой в настройки.
- **Доверенные сертификаты — только из зашифрованного хранилища.** Сборки до v1.0.49 хранили подтверждённые сертификаты в связке, и приложение переносило их оттуда при каждом запуске. Подложенный в связку элемент мог бы так навсегда добавить чужой сертификат. Теперь старые элементы удаляются не читая. Если вы обновляетесь со сборки старше v1.0.49, приложение один раз попросит подтвердить сертификат сервера.

#### MCP: что изменилось

- **`get_mail_attachment` — файлы до 150 МБ** (было 25 МБ). В памяти приложение держит не больше одного такого файла.
- **Клиенты спрашиваются точнее.** Отдельно от обычного запуска спрашиваются: подключение к сокету в обход моста, Electron-приложение в режиме Node, запуск с модулем предзагрузки (`-r`, `--require`, `--import`, `--loader`, в том числе из `NODE_OPTIONS`) и с отладчиком (`--inspect*`, `--remote-debugging-*`). Раньше `node -r другой.js разрешённый.js` получал разрешение `разрешённый.js`. Клиенты с `-r` в командной строке после обновления спросят разрешение один раз заново.
- **Невидимые символы.** Пустая клетка Брайля (U+2800) отвергается в тексте встречи, ответа на приглашение и письма (`create_meeting`, `cancel_meeting`, `respond_to_meeting`, `prepare_mail`) так же, как символы нулевой ширины: цепочкой таких клеток можно было увести часть текста за край окна подтверждения.
- **Окно подтверждения встречи** показывает всех участников, если домен вашей организации не удалось определить.
- **`list_mail` не повторяет тред на стыке страниц.** Последний тред страницы больше не приходит ещё раз ни в том же вызове, ни по `next_cursor`, а при `limit: 1` курсор больше не зацикливается.

#### Установка

1. Скачайте `.zip`, распакуйте и перенесите `OWAWidget.app` в `/Applications`.
2. Запустите приложение — дополнительных шагов не нужно.
3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### Works without EWS

- **Invitation answers and email work where EWS is closed.** Answering invitations, sending email, creating and cancelling meetings, category colours and colleagues' profiles now go the same way as OWA on the web (`service.svc`). They used to go through EWS and failed with "HTTP 404" on servers where EWS is closed. EWS stays as a fallback: the app turns to it only when the server did not accept the request, so an email or an invitation is never sent twice.

#### Mail

- **Pinned emails get their own section.** Emails pinned in OWA are gathered at the top of the list under "Pinned"; the rest are grouped by day as before. Pinned emails used to get their own day headers, and the ordinary list below them started with a second "Today". A pinned email's time includes the day ("Fri 18:54"), and it is never folded into a system sender's group.
- **Section headers stay put.** While you scroll, the current section's header ("Today", "Friday, 27 November", "Earlier") stays at the top. The top dividers of the list, the email and the agenda now line up.
- **Attachments of any size.** "Save" and "Preview" in the mail window no longer refuse files over 25 MB: the attachment is downloaded straight to disk. The saved file gets ordinary permissions, and a file with the same name is replaced only once the new one has fully arrived.
- **A long recipient list no longer covers the email.** Clicking a "To" line with dozens of names used to unfold it over the meeting box below. Lines that don't fit now open with "Show all". The link explanation and the MCP client's command line in the client question work the same way.

#### Security

- **The password is bound to its server.** The password in the Keychain is stored together with the server, port and login it was entered for, so an account whose server was changed behind your back does not get it. Nothing needs to be re-entered, with one exception: an account left over from a very old build that kept it in plain settings asks for its password once.
- **An account without a password no longer vanishes silently.** If an Exchange account has no usable password, the popover shows a banner linking to Settings.
- **Trusted certificates come only from encrypted storage.** Builds before v1.0.49 kept confirmed certificates in the Keychain, and the app moved them over on every launch, so an item planted there could have trusted a stranger's certificate for good. Those old items are now deleted unread. If you are updating from a build older than v1.0.49, the app asks you to confirm the server's certificate once more.

#### MCP: what changed

- **`get_mail_attachment` handles files up to 150 MB** (was 25 MB). The app keeps at most one such file in memory.
- **Clients are asked about more precisely.** These are asked about separately from a plain launch: connecting to the socket without the bridge, an Electron app running as Node, a launch with a preload module (`-r`, `--require`, `--import`, `--loader`, including via `NODE_OPTIONS`) and with a debugger (`--inspect*`, `--remote-debugging-*`). `node -r other.js allowed.js` used to get `allowed.js`'s permission. Clients with `-r` on their command line will be asked once more after the update.
- **Invisible characters.** A blank Braille cell (U+2800) is refused in meeting, invitation-reply and email text (`create_meeting`, `cancel_meeting`, `respond_to_meeting`, `prepare_mail`) just like zero-width characters: a run of them could push part of the text past the edge of the confirmation window.
- **The meeting confirmation window** lists every attendee when your organisation's domain could not be determined.
- **`list_mail` no longer repeats a thread between pages.** The last thread of a page no longer comes again, either within the same call or through `next_cursor`, and with `limit: 1` the cursor no longer loops.

#### Installation

1. Download the `.zip`, unzip it and move `OWAWidget.app` to `/Applications`.
2. Launch the app — no extra steps needed.
3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.65 - 2026-11-25

### RU

#### В приложении

- **Цвет встречи — как в Outlook.** Раньше цвет угадывался по названию категории, поэтому «Желтая категория» была жёлтой, а своя категория вроде «Английский» оставалась без цвета. Теперь приложение берёт цвета из вашего списка категорий Exchange: встреча окрашивается в цвет своей первой цветной категории, а поддерживаются все 25 цветов Outlook. Список обновляется раз в 15 минут. Если его не удалось получить (или календарь не из Exchange), цвет, как и раньше, угадывается по названию.

#### MCP: новый инструмент

- **`get_mail_attachment`** — скачать вложение письма или вставленную в него картинку (скриншот, логотип в подписи), кусками до 4 МБ, файл до 25 МБ. Картинка приходит блоком `image`, остальные файлы — `resource`. Вложенные письма не отдаются. Включается отдельным переключателем «Давать скачивать вложения» в «Настройки → AI (MCP) → Почта», по умолчанию выключен. Пока он выключен, ответы о почте такие же, как раньше.

#### MCP: что изменилось

- **Картинки в вёрстке письма.** Если вложения включены, `include_html` у `get_mail_thread` и `get_mail_message` больше не выбрасывает вставленные картинки: они остаются ссылками `cid:<content id>`, а рядом `inline_images` с `attachment_id` каждой. У файлов в `attachments` появился `attachment_id` для `get_mail_attachment`. В `settings` у `get_status` и `get_changes` есть `download_attachments`.
- **Категории встреч.** У встречи с категориями в `list_events` (и в `get_changes`) есть `categories`: `[{name, color}]`, где `color` — цвет категории в Outlook (`preset0`…`preset24`). `get_changes` сообщает изменение категорий встречи как `changed: categories`, а не `other`.

#### Установка

1. Скачайте `.zip`, распакуйте и перенесите `OWAWidget.app` в `/Applications`.
2. Запустите приложение — дополнительных шагов не нужно.
3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### In the app

- **Meetings take their colour from Outlook.** The colour used to be guessed from the category's name, so "Yellow category" came out yellow and a category of your own, like "English", got none. The app now reads the colours from your Exchange category list: a meeting shows in the colour of its first coloured category, and all 25 Outlook colours are supported. The list is refreshed every 15 minutes. When it can't be read (or the calendar is not Exchange), the colour is guessed from the name as before.

#### MCP: new tool

- **`get_mail_attachment`** downloads an email's attachment or a picture pasted into it (a screenshot, a logo in a signature), in chunks of up to 4 MB, files up to 25 MB. A picture comes as an `image` block, other files as a `resource`. Attached emails are not given out. It has its own switch, "Let assistants download attachments", in Settings → AI (MCP) → Mail, off by default. While it is off, mail answers are the same as before.

#### MCP: what changed

- **Pictures in an email's layout.** With attachments on, `include_html` in `get_mail_thread` and `get_mail_message` no longer drops pasted pictures: they stay as `cid:<content id>` links, with `inline_images` giving each one's `attachment_id`. Files in `attachments` now carry an `attachment_id` for `get_mail_attachment`. `settings` in `get_status` and `get_changes` has `download_attachments`.
- **Meeting categories.** A meeting with categories has `categories` in `list_events` (and in `get_changes`): `[{name, color}]`, `color` being the category's Outlook colour (`preset0`…`preset24`). `get_changes` reports a change of a meeting's categories as `changed: categories` rather than `other`.

#### Installation

1. Download the `.zip`, unzip it and move `OWAWidget.app` to `/Applications`.
2. Launch the app — no extra steps needed.
3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.64 - 2026-11-24

### RU

#### В приложении

- **Ответ на приглашение не откатывается синком.** Если синхронизация уже шла, когда вы ответили на встречу (например, сразу после ответа на серию в панели приглашений), она могла вернуть встречу без ответа, и до следующей синхронизации (до 5 минут) поповер и MCP показывали старый ответ. Теперь такой синк сохраняет ваш ответ, а следующий снова берёт ответ из Exchange.

#### MCP: что изменилось

- **MCP: только письма систем.** У `list_mail` и `search_mail` новый `only: "systems"` — обратный `only: "people"`: только CI, трекеры, no-reply и другая автоматическая почта (`from_system`). `search_mail` пишет в `skipped_from_people`, сколько писем людей пропущено.
- **MCP: `list_mail` с фильтром не теряет продолжение.** Если на двух прочитанных страницах папки не нашлось ни одной подходящей под `only` цепочки, ответ был пустым и без `next_cursor`, и ассистент считал, что писем больше нет. Теперь курсор идёт после последней просмотренной цепочки, а `note` объясняет, что читать дальше. Полный `limit` вместе с `since` тоже больше не теряет курсор из-за более старого письма ниже на странице.

#### Установка

1. Скачайте `.zip`, распакуйте и перенесите `OWAWidget.app` в `/Applications`.
2. Запустите приложение — дополнительных шагов не нужно.
3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### In the app

- **An answer to an invitation is no longer undone by a sync.** A sync already on its way when you answered a meeting (say, right after answering a series in the invitation panel) could bring the meeting back unanswered, and until the next sync (up to 5 minutes) the popover and MCP showed the old answer. Such a sync now keeps your answer, and the next one takes it from Exchange again.

#### MCP: what changed

- **MCP: system mail only.** `list_mail` and `search_mail` take a new `only: "systems"`, the reverse of `only: "people"`: just CI, trackers, no-reply and other automated mail (`from_system`). `search_mail` says in `skipped_from_people` how many people's conversations it left out.
- **MCP: a filtered `list_mail` keeps its place.** When the two folder pages it read held no conversation matching `only`, the answer came back empty and without `next_cursor`, and the assistant took the folder as done. The cursor now goes on after the last conversation looked at, and a `note` says to read on. A full `limit` with `since` no longer loses the cursor because of an older message further down the page.

#### Installation

1. Download the `.zip`, unzip it and move `OWAWidget.app` to `/Applications`.
2. Launch the app — no extra steps needed.
3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.63 - 2026-11-23

### RU

#### В приложении

- **Ответ на приглашение — для серии, без письма и с комментарием.** В карточке встречи можно выбрать «Вся серия» или «Это событие» (пока ни одно событие серии не отвечено, по умолчанию — серия), снять «Сообщить организатору» и добавить комментарий до 2000 знаков. В панели приглашений у каждой строки колокольчик, свёрнутая серия отвечается целиком, а итог ответа виден 2 секунды. В колонке «Входящие» строка ×N теперь отвечает на всю серию (раньше — только на первое событие), а в меню есть «Без уведомления» и «С комментарием…». Новая настройка «Сообщать организатору об ответе» (по умолчанию включена). После ответа на серию приложение синхронизируется и показывает тот ответ, который сохранил Exchange.
- **Ссылки `owawidget://` открывают почту.** `owawidget://mail` выводит окно почты на передний план, `owawidget://thread?id=…` открывает беседу, `owawidget://message?id=…` — беседу с развёрнутым письмом. Так письмо можно открыть из уведомления ассистента или из заметки. Ссылки только показывают и ничего не меняют; если почта выключена, ссылка ничего не делает.
- **Поиск почты только по фильтрам находит письма.** Поиск по одному отправителю, датам или вложениям без слов возвращал пустой результат: Exchange не ищет с пустым запросом. Теперь фильтры уходят в сам запрос. Это чинит поиск в окне почты и «связанную почту» встречи. Кроме того, поиск сразу по нескольким отправителям раньше всегда возвращал пустой список, а теперь находит письма от любого из них.

#### MCP: новые инструменты

Каждый инструмент, который что-то меняет, включается своим переключателем в «Настройки → AI (MCP)»; по умолчанию все выключены.

- **`respond_to_meeting`** — принять, «под вопросом» или отклонить приглашение: одно событие или серию, с комментарием или без письма организатору. Отправляется только после кнопки в окне OWA Widget. Повторный такой же ответ ничего не шлёт. Переключатель «Разрешить отвечать на приглашения».
- **`set_mail_read`** — отметить цепочки писем прочитанными или непрочитанными, до 50 за вызов. Переключатель «Менять отметки писем: прочитано».
- **`move_mail`** — перенести цепочку в «Архив» или в свою папку. Ответ содержит `undo_id`, по которому перенос отменяется в течение суток. В «Удалённые», «Черновики», «Отправленные», «Нежелательную почту» и другие системные папки переноса нет. **`set_mail_flag`** — поставить или снять флажок. Оба инструмента — переключатель «Переносить письма и ставить флажки».
- **`get_changes`** — что изменилось в календаре и во «Входящих» с прошлого вызова, по курсору. Подписка на ресурс `owawidget://changes` сообщает клиенту, когда пора спросить.
- **`get_person_profile`** — должность, отдел, офис, город и руководитель человека из адресной книги, до 10 адресов за вызов.
- **`get_my_org`** — руководитель, цепочка подчинения, коллеги и прямые подчинённые; по желанию — уровень ниже.

#### MCP: что изменилось

- **Приглашения в почте — как в окне почты.** У письма-встречи в `get_mail_thread` и `get_mail_message` в `meeting` теперь есть встреча календаря (`event_id`, тот же, что в `list_events`), ответ пользователя (`my_response`), `is_recurring` у серии и `cancelled` у отменённой, а у приглашения — `conflicts`: другие встречи в то же время (без отменённых, отклонённых и встреч на весь день). В `list_mail`, `search_mail` и `get_mail_digest` у цепочки писем-встреч одного рода — `kind`, у приглашения — `meeting` со временем встречи. `respond_to_meeting` принимает `message_id` приглашения вместо `event_id` — так можно ответить и на встречу за пределами синхронизированного окна календаря. Формально меняется одно поле: `response` у ответа участника теперь в snake_case, как все значения в MCP (`not_responded` вместо `notResponded`); на деле у ответа участника бывают только `accepted`, `tentative` и `declined`, и они прежние.
- **Клиент заранее знает, что разрешено.** `get_status` и `get_changes` отдают `settings`: для каждого переключателя «Настройки → AI (MCP)» — включён ли он и как называется в окне настроек (то же название, что в отказе `setting_disabled`). Раньше права на встречи клиент узнавал только по отказу и до первой попытки показывал их как «неизвестно». Переключение тумблера доходит до подключённого клиента без переподключения: подписка `owawidget://changes` звонит, а смена набора почтовых инструментов приходит `notifications/tools/list_changed`.
- **Вёрстка письма по просьбе клиента.** У `get_mail_thread` и `get_mail_message` новый аргумент `include_html`: рядом с `text` приходит очищенная HTML-вёрстка письма (таблицы с пустыми ячейками, жирный, курсив, цвета, внешние картинки, ссылки; без скриптов, форм, стилей и скрытого текста). Нужен клиентам, которые сами рисуют письмо; без аргумента ответ прежний.
- **Машинный код отказа.** Каждый отказ (`isError: true`) кроме текста несёт `structuredContent.error_code` — например, `setting_disabled`, `user_declined`, `not_found`, `rate_limited`, `offline`. Если отказ из-за выключенной настройки, в `setting` есть её название. Коды каждого инструмента перечислены в его описании. Частичные неудачи (`failed[]`, `profiles[]`, `results[]`) несут `code` рядом с причиной.
- **Ответы о почте короче.** `get_mail_thread` по умолчанию не повторяет адресатов у старых писем: показывает только, кто добавился или выбыл по сравнению с соседним письмом. Тему он повторяет только если она отличается, а подпись в конце письма срезает. Цепочка из 10 писем стала примерно вдвое короче; прежний формат — `detail: "full"`. В `list_mail` и `search_mail` поле `to` — первые три имени и `to_more`, а `folder_id` у цепочки во «Входящих» больше не приходит.
- **`search_mail` ищет лучше.**
  - `only: "people"` отбрасывает рассылки систем (Jira, Confluence, роботы) и дочитывает следующие страницы.
  - `limit` больше 25 теперь работает: Exchange отдаёт за запрос не больше 25 строк, и раньше `limit: 50` молча давал 25.
  - Если запрос из нескольких слов ничего не нашёл, `per_word` показывает, сколько нашло каждое слово по отдельности.
  - `suggested_filters` приходят чаще.
- **`list_events` находит слово в любой форме:** «телефония» находит «…по исходящей телефонии».
- **`find_people` отдаёт должность и офис.** Раньше на месте должности мог оказаться отдел или компания.
- **`open_url`** в `get_mail_thread` и `get_mail_message` — ссылка, которая открывает письмо в OWA Widget.

#### Установка

1. Скачайте `.zip`, распакуйте и перенесите `OWAWidget.app` в `/Applications`.
2. Запустите приложение — дополнительных шагов не нужно.
3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### In the app

- **Answer an invitation for the whole series, without an email, or with a comment.** The meeting card lets you pick "Whole series" or "This event" (the series is the default until any event of it has been answered), untick "Tell the organizer" and add a comment of up to 2000 characters. In the invitations panel every row has a bell, a collapsed series is answered as a whole, and the result shows for 2 seconds. In the Inbox column a ×N row now answers the whole series (before, only its first event), and its menu has "Without notifying" and "With a comment…". A new setting, "Tell the organizer about my answer", is on by default. After answering a series the app syncs and shows the answer Exchange actually kept.
- **`owawidget://` links open mail.** `owawidget://mail` brings the mail window forward, `owawidget://thread?id=…` opens a conversation, and `owawidget://message?id=…` opens a conversation with that message expanded. This lets an assistant's notification or a note open a message. The links only show things and change nothing; with mail turned off they do nothing.
- **Mail search by filters alone finds mail.** Searching by just a sender, dates or attachments, with no words, came back empty, because Exchange does not search with an empty query. The filters now go into the query itself. This fixes search in the mail window and a meeting's related mail. A search by several senders at once also always came back empty; it now finds mail from any of them.

#### MCP: new tools

Every tool that changes something has its own switch in Settings → AI (MCP), and all of them are off by default.

- **`respond_to_meeting`** accepts, tentatively accepts or declines an invitation: one event or the series, with a comment or without an email to the organizer. It is sent only after the user presses the button in OWA Widget's window, and repeating the same answer sends nothing. Switch: "Allow answering invitations".
- **`set_mail_read`** marks conversations read or unread, up to 50 per call. Switch: "Let assistants change mail marks: read".
- **`move_mail`** moves a conversation to Archive or to one of the user's folders. Its answer has an `undo_id` that moves it back for a day. Nothing goes to Deleted Items, Drafts, Sent Items, Junk Email or other system folders. **`set_mail_flag`** sets or clears a flag. Switch for both: "Let assistants move and flag mail".
- **`get_changes`** returns what changed in the calendar and the Inbox since the last call, by cursor. A subscription to the `owawidget://changes` resource tells the client when to ask.
- **`get_person_profile`** returns a person's title, department, office, city and manager from the address book, up to 10 addresses per call.
- **`get_my_org`** returns the manager, the reporting chain, peers and direct reports, and optionally the level below.

#### MCP: what changed

- **Invitations in mail as the mail window shows them.** A meeting message's `meeting` in `get_mail_thread` and `get_mail_message` now has its calendar meeting (`event_id`, the same as in `list_events`), the user's answer (`my_response`), `is_recurring` for a series and `cancelled` for a cancelled one, and an invitation has `conflicts`: the user's other meetings at that time (no cancelled, declined or all-day ones). In `list_mail`, `search_mail` and `get_mail_digest` a conversation of meeting messages of one kind has `kind`, and an invitation `meeting` with the meeting's time. `respond_to_meeting` takes the invitation's `message_id` instead of `event_id`, so a meeting outside the synced calendar window can be answered too. Formally one field changes: `response` of an attendee's answer is now in snake_case like every value in MCP (`not_responded` instead of `notResponded`); in practice an attendee's answer is only `accepted`, `tentative` or `declined`, which stay as they were.
- **Clients know up front what is allowed.** `get_status` and `get_changes` return `settings`: for every switch in Settings → AI (MCP), whether it is on and its name in the settings window (the same name a `setting_disabled` refusal gives). Before, a client learned about the meeting switches only from a refusal and showed them as "unknown" until the first try. Flipping a switch reaches a connected client without reconnecting: the `owawidget://changes` subscription rings, and a change in the mail tools comes as `notifications/tools/list_changed`.
- **Message markup on request.** `get_mail_thread` and `get_mail_message` take a new `include_html` argument: next to `text` comes the message's cleaned HTML (tables with their empty cells, bold, italics, colours, web images, links; no scripts, forms, style sheets or hidden text). For clients that draw the message themselves; without it the answer is unchanged.
- **Machine-readable refusal codes.** Every refusal (`isError: true`) now carries `structuredContent.error_code` next to the text, such as `setting_disabled`, `user_declined`, `not_found`, `rate_limited` or `offline`. A refusal caused by a switch that is off names it in `setting`. Each tool's description lists its codes. Partial failures (`failed[]`, `profiles[]`, `results[]`) carry `code` next to the reason.
- **Shorter mail answers.** By default `get_mail_thread` does not repeat recipients on older messages: it shows only who joined or left compared with the neighbouring message. It repeats the subject only when it differs and cuts the signature at the end of a message. A 10-message conversation is about half as long; `detail: "full"` gives the old format. In `list_mail` and `search_mail`, `to` holds the first three names plus `to_more`, and a conversation in the Inbox no longer has a `folder_id`.
- **Better `search_mail`.**
  - `only: "people"` drops automated mail (Jira, Confluence, bots) and reads further pages to fill the page.
  - A `limit` above 25 now works: Exchange returns at most 25 rows per request, so `limit: 50` used to give 25 without saying so.
  - When a query of several words finds nothing, `per_word` shows how many results each word finds on its own.
  - `suggested_filters` come more often.
- **`list_events` matches words in any form:** "телефония" finds "…по исходящей телефонии".
- **`find_people` returns title and office.** Before, a department or company could show up as the title.
- **`open_url`** in `get_mail_thread` and `get_mail_message` is a link that opens the message in OWA Widget.

#### Installation

1. Download the `.zip`, unzip it and move `OWAWidget.app` to `/Applications`.
2. Launch the app — no extra steps needed.
3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.62 - 2026-11-19

### RU

#### Что изменилось

- **Таймлайн на macOS 27.** При открытии поповера список снова прокручивается к текущему часу, а не остаётся на полуночи.
- **Другой день — сразу к встречам.** Если на привычном часе встреч не видно, таймлайн прокручивается к первой встрече дня: воскресенье в 20:00 больше не выглядит пустым.
- **«Сегодня встреч больше нет».** Когда встречи на сегодня закончились, в поповере полоса с ближайшей следующей встречей; по клику открывается её день.
- **Новая встреча — на ближайшее рабочее время** (пн–пт, 09:00–18:00): вечером — на завтра, в пятницу вечером и в выходные — на следующую неделю.
- **Почта: пересланное письмо видно целиком.** Exchange отрезал пересланную часть вместе с картинками как цитату, и если исходного письма нет в ящике, её нельзя было увидеть. Кнопка показа цитаты теперь есть и в беседе из одного письма.
- **Тексты:** «за 1 минуту» вместо «за 1 минута» в напоминаниях; строка меню по-русски — «2 дн», «12 мин», «Через 7 мин»; подсказка горячих клавиш называет оба сочетания; в «О приложении» упомянуты почта и календари Google/iCloud.

#### Установка

1. Скачайте `.zip`, распакуйте и перенесите `OWAWidget.app` в `/Applications`.
2. Запустите приложение — дополнительных шагов не нужно.
3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- **Timeline on macOS 27.** When the popover opens, the list scrolls to the current hour again instead of staying at midnight.
- **Another day opens at its meetings.** If no meeting shows at the usual hour, the timeline scrolls to the day's first meeting: Sunday at 8 PM no longer looks empty.
- **"No more meetings today".** Once today's meetings are over, the popover shows a strip with the next meeting; clicking it opens that day.
- **New meetings start at the nearest working time** (Mon–Fri, 9:00–18:00): tomorrow in the evening, next week on Friday evening and at weekends.
- **Mail: forwarded messages show in full.** Exchange cut the forwarded part, images included, as a quote, and when the original message was not in the mailbox there was no way to see it. The show-quote button is now there in a one-message conversation too.
- **Wording:** Russian menu bar units and reminder text are fixed, the shortcut hint names both shortcuts, and About mentions mail and Google/iCloud calendars.

#### Installation

1. Download the `.zip`, unzip it and move `OWAWidget.app` to `/Applications`.
2. Launch the app — no extra steps needed.
3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.61 - 2026-10-23

### RU

#### Что изменилось

- **«Обзор» в окне почты.** Когда письмо не открыто, вместо пустой читалки — сводка дня: нагрузка (сколько встреч, сколько времени в них, свободные окна) с полосой рабочего дня, ближайшая встреча с кнопкой «Подключиться», счётчики писем, приглашения с ответом ✓ ? ✕ (с подтверждением), важное и с флажком, свободные коллеги и папки с непрочитанным. Всё из уже загруженных данных, без лишних запросов. Вернуться к обзору — кнопка «Обзор» в тулбаре или Esc.
- **Новое окно настроек.** Вместо вкладок — боковая панель с разделами и поиском: «уведомления» находит Напоминания, Приглашения и Почту. Длинные пояснения спрятаны под «?», настройки применяются сразу, без кнопки «Сохранить». Ни одна настройка не потерялась.
- **Приложение стало легче.** В простое оно нагружает процессор примерно в 7 раз меньше, а первое открытие поповера после запуска так же быстрое, как следующие.
- **Поповер аккуратнее.** Единая шкала шрифтов, понятные пустые состояния («Встреч нет», «Загружаем встречи…», приветствие при первом запуске), кнопка «Открыть настройки» при ошибке синхронизации. Кнопки выхода в шапке больше нет — её легко было нажать случайно: выход в меню шестерёнки и по ⌘Q. Настройки и новая встреча открываются поверх поповера, а не под ним.
- **Почта:** фильтр «Только новые» — кнопкой в тулбаре; группировка писем по беседам и «Отметить всё прочитанным».
- **AI-ассистент может отменить встречу** (MCP `cancel_meeting`): свою — отменить для всех, приглашение — отклонить или удалить. Каждое действие подтверждается в окне приложения; включается отдельной настройкой в разделе AI (MCP).

#### Установка

1. Скачайте `.zip`, распакуйте и перенесите `OWAWidget.app` в `/Applications`.
2. Запустите приложение — дополнительных шагов не нужно.
3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- **Overview in the mail window.** With no message open, the reader shows a summary of the day instead of an empty page: today's load (meetings, time in them, free windows) on a strip of the working day, the next meeting with Join, mail counts, invitations to answer with ✓ ? ✕ (after a confirmation), important and flagged mail, free colleagues and folders with unread mail. All from data already loaded, with no extra requests. The Overview button in the toolbar or Esc brings it back.
- **New Settings window.** A sidebar with sections and search instead of tabs: "notifications" finds Reminders, Invitations and Mail. Long explanations sit behind "?", and changes apply at once, without a Save button. No setting was lost.
- **Lighter on the Mac.** At idle the app uses about 7 times less CPU, and the first popover open after launch is as fast as the following ones.
- **A tidier popover.** One type scale, clear empty states ("No meetings", "Loading meetings…", a welcome on first launch), and an Open Settings button when sync fails. The quit button is gone from the header, where it was easy to hit by accident: quit from the gear menu or with ⌘Q. Settings and New Meeting now open above the popover, not under it.
- **Mail:** the "New only" filter is a toolbar button; mail can be grouped by conversation, and "Mark all as read" was added.
- **AI assistants can cancel a meeting** (MCP `cancel_meeting`): your own is cancelled for everyone, an invitation is declined or deleted. Each action is confirmed in the app's window; it has its own switch under AI (MCP).

#### Installation

1. Download the `.zip`, unzip it and move `OWAWidget.app` to `/Applications`.
2. Launch the app — no extra steps needed.
3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.60 - 2026-10-21

### RU

#### Что изменилось

- **Календарь и занятость коллег загружаются стабильно.** Примерно половина запросов к Exchange падала с ошибкой «Cannot create an abstract class»: встречи обновлялись через раз, а поиск свободного времени иногда ничего не находил. Теперь запросы собираются так, как ждёт сервер.
- **AI-ассистент видит календарь дальше окна синхронизации** (MCP): `list_events`, `get_schedule_stats`, `find_events_with_person` и `match_event` читают встречи до года назад и на год вперёд, подгружая нужный период из Exchange. Само окно синхронизации приложения (неделя назад, месяц вперёд) не меняется.
- **Окно подтверждения встречи от AI-ассистента** (`create_meeting`) строже к скрытому тексту: невидимые символы, которые не рисуются на экране, но уходят получателю, теперь отклоняются, а не только помечаются предупреждением. Пробелы, неотличимые от обычного, заменяются на обычный, пробелы в конце строк убираются.

#### Установка

1. Скачайте `.zip`, распакуйте и перенесите `OWAWidget.app` в `/Applications`.
2. Запустите приложение — дополнительных шагов не нужно.
3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- **Calendar and colleagues' availability load reliably.** About half of the requests to Exchange failed with "Cannot create an abstract class": meetings refreshed every other time, and the free-time search sometimes found nothing. Requests are now built the way the server expects.
- **AI assistants see the calendar beyond the sync window** (MCP): `list_events`, `get_schedule_stats`, `find_events_with_person` and `match_event` read meetings up to a year back and a year ahead, loading the period from Exchange on demand. The app's own sync window (a week back, a month ahead) is unchanged.
- **The meeting confirmation window for AI assistants** (`create_meeting`) is stricter about hidden text: invisible characters that draw nothing on screen but reach the recipient are now rejected instead of only flagged. Spaces that look like a plain space become one, and trailing spaces are removed.

#### Installation

1. Download the `.zip`, unzip it and move `OWAWidget.app` to `/Applications`.
2. Launch the app — no extra steps needed.
3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.59 - 2026-10-16

### RU

#### Что изменилось

Этот выпуск закрывает уязвимости, найденные при аудите безопасности.

- **Пароль не уходит на чужой сервер.** Окно правки аккаунта больше не подставляет сохранённый пароль: пустое поле значит «не меняется». Если изменить адрес сервера или учётную запись, без нового пароля аккаунт не проверится и не сохранится. Раньше человек за разблокированным Mac мог вписать свой сервер и получить ваш пароль. Заодно окно правки открывается без вопроса связки ключей.
- **Редиректы на другой сервер** больше не уносят служебные заголовки Exchange, а на адреса `http://` приложение не переходит и пароль туда не отправляет.
- **Приглашение со специально испорченным текстом больше не вешает приложение.** Раньше такое тело письма разбиралось десятки секунд, и всё это время приложение не отвечало.
- **Окно подтверждения встречи от AI-ассистента** (MCP, `create_meeting`) показывает ровно то, что уйдёт:
  - кнопки **«Отправить»** и **«Изменить…»** срабатывают через долю секунды после появления окна, так что случайный клик ничего не отправит;
  - название показывается целиком, у длинного адреса виден домен;
  - текст с символами, меняющими направление письма, и адреса не латиницей отклоняются; о прочих невидимых символах окно предупреждает.
- **Настройки MCP-сервера** перенесены в зашифрованное хранилище: другая программа на Mac больше не может включить сервер в обход настроек. Если вы отключали **«Спрашивать разрешение у новых клиентов»**, после обновления этот переключатель снова включён — при необходимости выключите его ещё раз.
- Поток подключений от новых MCP-клиентов больше не стирает ваши решения «разрешить / запретить» по уже известным клиентам и не засыпает вас окнами вопросов.
- Тексты ошибок сервера больше не попадают в системный журнал macOS открытым текстом.

#### Установка

1. Скачайте `.zip`, распакуйте и перенесите `OWAWidget.app` в `/Applications`.
2. Запустите приложение — дополнительных шагов не нужно.
3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

This release fixes vulnerabilities found in a security audit.

- **Your password never goes to another server.** The account edit window no longer fills in the saved password: an empty field means "unchanged". If you change the server address or the account, it cannot be checked or saved without a new password. Before, someone at an unlocked Mac could enter their own server and receive your password. The edit window also opens without a keychain prompt now.
- **Redirects to another server** no longer carry Exchange request headers along, and the app no longer follows `http://` addresses or sends the password to them.
- **A deliberately malformed invitation no longer freezes the app.** Before, such a message body took tens of seconds to parse, and the app did not respond meanwhile.
- **The meeting confirmation window for AI assistants** (MCP, `create_meeting`) shows exactly what will be sent:
  - **Send** and **Edit…** respond only a moment after the window appears, so a stray click sends nothing;
  - the title is shown in full, and long addresses keep the domain visible;
  - text with direction-changing characters and non-Latin addresses is rejected; the window warns about other invisible characters.
- **MCP server settings** moved to encrypted storage: another program on the Mac can no longer turn the server on behind your back. If you had turned off **Ask before a new client reads the calendar**, it is on again after the update — turn it off once more if you need to.
- A flood of new MCP clients no longer erases your allow / deny decisions for known clients or buries you in permission prompts.
- Server error texts no longer go to the macOS system log in plain text.

#### Installation

1. Download the `.zip`, unzip it and move `OWAWidget.app` to `/Applications`.
2. Launch the app — no extra steps needed.
3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.58 - 2026-10-13

### RU

#### Что изменилось

- В панели о новых приглашениях заработали кнопки **«Принять»**, **«Под вопросом»** и **«Отклонить»**: ответ уходит в Exchange, и строка пропадает с панели. С появления панели в v1.0.52 эти кнопки ничего не делали.
- Кнопка **«Открыть»** в той же панели теперь показывает встречу в окне приложения.
- **«Скрыть»** теперь убирает приглашение и из счётчика ✉︎ в строке меню, а не только с панели.

#### Установка

1. Скачайте `.zip`, распакуйте и перенесите `OWAWidget.app` в `/Applications`.
2. Запустите приложение — дополнительных шагов не нужно.
3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- The **Accept**, **Tentative** and **Decline** buttons in the new invitations panel now work: the answer goes to Exchange and the row leaves the panel. Since the panel appeared in v1.0.52 these buttons did nothing.
- **Open** in the same panel now shows the meeting in the app window.
- **Hide** now also removes the invitation from the ✉︎ counter in the menu bar, not only from the panel.

#### Installation

1. Download the `.zip`, unzip it and move `OWAWidget.app` to `/Applications`.
2. Launch the app — no extra steps needed.
3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.57 - 2026-10-13

### RU

#### Что изменилось

- Приложение собирается в релизной конфигурации. Прежние версии по ошибке собирались в отладочной, и в них оставался код, нужный только при разработке.
- Из настроек пропал раздел **«Debug»**. Его кнопки нужны были только для проверки при разработке, а **«Force auth block»** останавливала синхронизацию с сообщением о неверном пароле.
- Приложение больше не пишет отладочные журналы. Если у вас подключены календари macOS (iCloud, Google и другие через приложение «Календарь»), прежние версии записывали названия их встреч, названия календарей и ссылки на звонки в файл `/tmp/owawidget_eventkit.log` открытым текстом, и его могли прочитать другие приложения и пользователи этого Mac. Встречи Exchange в этот файл не попадали. Файл удалится при перезагрузке Mac, можно удалить его и сразу: `rm /tmp/owawidget_*.log`.
- Приложение стало почти вдвое меньше: 28 МБ вместо 45.

#### Установка

1. Скачайте `.zip`, распакуйте и перенесите `OWAWidget.app` в `/Applications`.
2. Запустите приложение — дополнительных шагов не нужно.
3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- The app is now built in the release configuration. Earlier versions were built in the debug configuration by mistake and still carried code meant only for development.
- The **Debug** section is gone from Settings. Its buttons were only for testing during development, and **Force auth block** stopped syncing with a wrong-password message.
- The app no longer writes debug logs. If you connected macOS calendars (iCloud, Google and others through the Calendar app), earlier versions wrote their meeting titles, calendar names and call links in plain text to `/tmp/owawidget_eventkit.log`, which other apps and users of this Mac could read. Exchange meetings never went into that file. It is removed when the Mac restarts; you can also delete it right away: `rm /tmp/owawidget_*.log`.
- The app is almost half the size: 28 MB instead of 45.

#### Installation

1. Download the `.zip`, unzip it and move `OWAWidget.app` to `/Applications`.
2. Launch the app — no extra steps needed.
3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.56 - 2026-10-12

### RU

#### Что изменилось

- Новый MCP-клиент ничего не читает из календаря, пока вы не разрешите ему доступ в окне OWA Widget. Кто подключился, приложение определяет само, по процессу и подписи, а не со слов клиента. Клиенты, которые уже работали с приложением, разрешены автоматически.
- В **«Настройки» → «AI (MCP)»** появился список клиентов: кто подключался и когда, кнопки **«Разрешить»** и **«Запретить»**. О новом клиенте приходит уведомление. Вопрос можно выключить, тогда новые клиенты получают доступ сразу, а вы получаете уведомление.
- Там же добавлена готовая строка подключения для Codex.
- Окна вопроса о доступе и подтверждения встречи подписаны значком и названием OWA Widget, чтобы было видно, кто спрашивает.
- Таймлайн при каждом открытии окна показывает текущее время. Раньше он мог остаться на полуночи или там, где его пролистали несколько часов назад.
- Если на Mac выбран часовой пояс, которого не было в таблице приложения, запросы к Exchange уходили в московском поясе, и встречи и занятость коллег сдвигались. Таблица дополнена всеми поясами России, СНГ и частыми направлениями, даты запросов пишутся в том же поясе.

#### Установка

1. Скачайте `.zip`, распакуйте и перенесите `OWAWidget.app` в `/Applications`.
2. Запустите приложение — дополнительных шагов не нужно.
3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- A new MCP client reads nothing from your calendar until you allow it in OWA Widget's window. The app works out who connected itself, from the process and its signature, not from what the client says. Clients that already worked with the app stay allowed.
- **Settings → AI (MCP)** now lists clients: who connected and when, with **Allow** and **Deny** buttons. A new client brings a notification. You can turn the question off; new clients then get access at once and you get a notification.
- The same pane now has a ready-made connection line for Codex.
- The access question and the meeting confirmation window now carry OWA Widget's icon and name, so you can tell who is asking.
- The timeline shows the current time every time the window opens. Before, it could stay at midnight or where you left it hours ago.
- If your Mac used a time zone missing from the app's table, requests to Exchange went out in Moscow time, shifting meetings and colleagues' free/busy. The table now covers all Russian and CIS time zones and common destinations, and request dates use the same zone.

#### Installation

1. Download the `.zip`, unzip it and move `OWAWidget.app` to `/Applications`.
2. Launch the app — no extra steps needed.
3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.55 - 2026-10-07

### RU

#### Что изменилось

- OWA Widget теперь подключается к AI-ассистентам по протоколу MCP. Ассистент видит ваши встречи, ищет их по времени, участникам и названию, находит коллег в адресной книге Exchange и общее свободное время. Включается в **«Настройки» → «AI (MCP)»**, там же готовая строка подключения для вашего MCP-клиента.
- По умолчанию ассистент только читает календарь. Создание встреч включается отдельным переключателем, и каждая встреча проходит через окно подтверждения в приложении: **«Отправить»**, **«Отменить»** или **«Изменить…»**. Последнее открывает обычное окно создания встречи с заполненными полями.
- Включённый ассистент получает названия, места, описания и участников встреч. Эти данные уходят AI-сервису, которым вы пользуетесь, поэтому проверьте, разрешает ли это политика вашей компании.
- В окне приглашений ближайшие дни теперь называются словами: «Сегодня · 15:00–16:00», «Завтра · весь день».

#### Установка

1. Скачайте `.zip`, распакуйте и перенесите `OWAWidget.app` в `/Applications`.
2. Запустите приложение — дополнительных шагов не нужно.
3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- OWA Widget now connects to AI assistants over MCP. The assistant sees your meetings, finds them by time, attendees and title, looks up colleagues in the Exchange address book and finds shared free time. Turn it on in **Settings → AI (MCP)**, where you can also copy the ready-made connection line for your MCP client.
- By default the assistant only reads your calendar. Creating meetings has its own switch, and every meeting goes through a confirmation window in the app: **Send**, **Cancel** or **Edit…**. The last one opens the regular New Meeting window with the fields filled in.
- Once you turn the assistant on, meeting titles, locations, descriptions and attendees go to the AI service you use, so check that your company's policy allows it.
- The invitations window now names the nearest days in words: "Today · 15:00–16:00", "Tomorrow · all day".

#### Installation

1. Download the `.zip`, unzip it and move `OWAWidget.app` to `/Applications`.
2. Launch the app — no extra steps needed.
3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.54 - 2026-10-05

### RU

#### Что изменилось

- Приложение подписано Apple Developer ID и нотаризовано Apple. Скачанное приложение открывается двойным кликом, без команд в Терминале. Доступ к Календарю и разрешения связки ключей больше не сбрасываются после обновлений.
- **Один раз при обновлении на эту версию** macOS спросит доступ к связке ключей: по одному окну на ключ шифрования данных и на каждый аккаунт Exchange. Нажмите **«Разрешать всегда»**: обычное «Разрешить» пускает только на один запуск, и вопрос будет повторяться. Если вы подключали календари macOS, подтвердите и доступ к Календарю. Подпись меняется в последний раз, дальше эти вопросы не появятся.
- В окне создания встречи ячейка, где Exchange не вернул занятость одного из участников, показывалась свободной и скрывала занятость остальных. Теперь занятость видна, а такие ячейки отмечены нейтральным цветом и не предлагаются как свободное время.

#### Установка

1. Скачайте `.zip`, распакуйте и перенесите `OWAWidget.app` в `/Applications`.
2. Запустите приложение — дополнительных шагов не нужно.
3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- The app is now signed with an Apple Developer ID and notarized by Apple. A downloaded copy opens with a double click, no Terminal commands needed. Calendar access and Keychain permissions no longer reset after updates.
- **Once, when updating to this version,** macOS asks for access to the Keychain: one prompt for the data encryption key and one for each Exchange account. Click **Always Allow**: plain "Allow" lets the app in for one launch only, and the prompt keeps coming back. If you added macOS calendars, confirm Calendar access as well. The signature changes for the last time; these prompts will not appear again.
- In the new meeting window, a cell where Exchange returned no free/busy data for one attendee was shown as free and hid everyone else's conflicts. Conflicts now show, and such cells get a neutral color and are never offered as free time.

#### Installation

1. Download the `.zip`, unzip it and move `OWAWidget.app` to `/Applications`.
2. Launch the app — no extra steps needed.
3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.53 - 2026-09-29

### RU

#### Что изменилось

- Исправлена «Ошибка отправки» при ответе на приглашение. Если приложение какое-то время не обращалось к серверу, первый ответ («Принять», «Под вопросом» или «Отклонить») не доходил до Exchange: срабатывало только повторное нажатие. Теперь приложение заново подключается к серверу и отправляет ответ с первого раза. То же исправлено при создании встречи.
- Если Exchange отклонил ответ на приглашение, приложение больше не показывает его как отправленный.
- Ответ на перенесённую встречу отправляется, даже если после последней синхронизации встреча успела ещё раз измениться на сервере.
- Раздел «Новые приглашения» в поповере теперь можно отключить в настройках, по умолчанию он выключен. Счётчик ✉︎ в строке меню работает только вместе с этим разделом. Панель о новых приглашениях от этой настройки не зависит.
- Причина сбоя ответа на приглашение или создания встречи записывается в диагностику («Скопировать диагностику») — без названий встреч и адресов.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Fixed "Failed to send response" when answering an invitation. If the app had not talked to the server for a while, the first answer ("Accept", "Tentative" or "Decline") never reached Exchange, and only a second click worked. The app now reconnects to the server and sends the answer on the first try. Creating a meeting had the same problem and is fixed too.
- When Exchange rejects an answer to an invitation, the app no longer shows it as sent.
- An answer to a moved meeting now goes through even if the meeting changed on the server again after the last sync.
- The "New invitations" section of the popover can now be turned off in Preferences. It is off by default. The ✉︎ badge in the menu bar works only together with this section. The new-invitations panel does not depend on this setting.
- The reason an invitation answer or a new meeting failed is written to the diagnostics ("Copy diagnostics"), without meeting titles or addresses.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove the quarantine attributes (only needed on the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.52 - 2026-09-28

### RU

#### Что изменилось

- Приложение может сообщать о новых приглашениях. После каждой синхронизации календарь Exchange сравнивается с прошлым состоянием, и новые приглашения, переносы и отмены встреч показываются в плавающей панели. Она остаётся на экране, пока вы её не закроете. Прямо из панели можно ответить на приглашение или открыть встречу. Об отмене сообщается, только если вы принимали встречу. Функция включается в настройках пунктом «Сообщать о новых приглашениях» и по умолчанию выключена.
- Пока на приглашение нет ответа, оно учитывается в счётчике ✉︎ в строке меню и в новом разделе «Новые приглашения» в поповере. «Скрыть» убирает приглашение оттуда без ответа. Счётчик в строке меню можно отключить отдельно.
- Повторы серий, которые каждый день попадают в окно синхронизации на 30 дней вперёд, не считаются новыми приглашениями. При первой синхронизации аккаунта текущее состояние календаря запоминается без уведомлений.
- Название встречи можно скопировать. В шапке карточки встречи при наведении на название появляется кнопка копирования, а полное название видно во всплывающей подсказке. По правому клику на встрече (в карточке, строке списка, на таймлайне или в баннере) открывается меню: скопировать название, ссылку или название со временем и ссылкой.
- Окна «Доступна новая версия» и прогресса установки обновления теперь показываются поверх остальных окон. Раньше они терялись за окнами других приложений, и обновление оставалось незавершённым.
- Окно создания встречи полностью переведено. Статусы участников, подписи слотов, варианты длительности и экран успеха раньше были только на русском, а дни и месяцы выводились на языке системы. Теперь всё показывается на языке приложения.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- The app can now tell you about new invitations. After every sync the Exchange calendar is compared with its previous state, and new invitations, moved meetings and cancellations appear in a floating panel. The panel stays on screen until you close it. From the panel you can respond to an invitation or open the meeting. A cancellation is reported only for meetings you accepted. Turn it on with "Tell me about new invitations" in Preferences. It is off by default.
- Until you respond, an invitation is counted by the ✉︎ badge in the menu bar and listed in the new "New invitations" section of the popover. "Hide" removes it from there without responding. The menu bar badge can be turned off separately.
- Each day the 30-day sync window picks up another occurrence of every recurring series. These occurrences are not treated as new invitations. On an account's first sync the calendar is recorded without any notifications.
- Meeting titles can be copied. Hover over the title in the meeting details header to reveal a copy button; the full title also shows in a tooltip. Right-click a meeting in the details header, list row, timeline or banner to copy its title, its link, or its title with time and link.
- The "A new version is available" window and the install progress window now stay above all other windows. They used to get lost behind other apps' windows, so updates went unfinished.
- The Create Meeting window is fully localized. Attendee statuses, slot labels, duration chips and the success screen used to appear only in Russian, and day and month names followed the system language. Everything now uses the app language.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove the quarantine attributes (only needed on the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.51 - 2026-09-14

### RU

#### Что изменилось

- По стрелкам переключения дат наконец можно попасть с первого раза. Раньше нажатие засчитывалось только точно по самому значку — области было около 7×11 точек, и промахнуться было легче, чем попасть. Теперь кнопка занимает 40×30 точек и дотягивается до края окна, а под курсором подсвечивается, так что видно, куда целиться. Сама стрелка осталась там же и того же размера. Спасибо за обратную связь — без неё это бы так и осталось незамеченным.
- Даты теперь листаются свайпом двумя пальцами по трекпаду: вправо — предыдущий день, влево — следующий, как «назад» и «вперёд» в браузере. Вертикальная прокрутка расписания не задета, и полоса событий на весь день по-прежнему прокручивается сама по себе.
- Смена дня показывается перелистыванием страницы, а на трекпадах с Force Touch отдаётся щелчком. Свайп — жест вслепую: ни кнопка не подсвечивается, ни курсор никуда не движется, и без отклика непонятно, засчитался он или нет. Упор в край доступного диапазона (неделя назад, месяц вперёд) ощущается иначе, чем удачное перелистывание.
- Переключение дня оставляет расписание на том же времени суток. Открыли сегодняшний день около девяти утра, перешли на завтра — увидите снова примерно девять, а не начало суток.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- The date arrows can finally be hit on the first try. A click used to register only on the glyph itself — an area of roughly 7×11 points, easier to miss than to hit. The button is now 40×30 points and reaches the window's edge, and it lights up under the pointer so you can see what you are aiming at. The arrow itself sits where it always did, at the same size. Thanks for the feedback — this would have gone unnoticed otherwise.
- Dates can now be paged with a two-finger swipe on the trackpad: right for the previous day, left for the next, the way back and forward work in a browser. Scrolling the timeline vertically is untouched, and the all-day strip still scrolls on its own.
- A day change is shown as a page turn, and answered with a tap on Force Touch trackpads. A swipe is a blind gesture: no button lights up, no cursor moves, and without an answer there is no telling whether it registered. Running into the end of the available range (a week back, a month ahead) feels different from a successful turn.
- Changing the day keeps the timeline at the same time of day. Look at today around nine in the morning, move to tomorrow, and you land near nine again rather than at midnight.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove the quarantine attributes (only needed on the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.50 - 2026-09-03

### RU

#### Что изменилось

- Правка в отрисовке кнопки «Присоединиться». У части пользователей значок и подпись на кнопке звонка иногда появлялись вверх ногами — и в баннере ближайшей встречи, и в карточке встречи. Шрифт и цвет теперь задаются самим значку и тексту, а не наследуются от контейнера: это единственное, чем эта кнопка отличалась от остальных кнопок приложения, где перевёрнутой отрисовки никто не видел. Внешне кнопка осталась прежней. Если перевёрнутая кнопка встретится снова — напишите, значит причина в другом.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- A fix for how the "Join" button is drawn. For some users the icon and label on the join button occasionally appeared upside down — both in the next-meeting banner and in the meeting card. Font and colour are now set on the icon and the text themselves instead of being inherited from their container: that was the only thing setting this button apart from the app's other buttons, where nobody has seen flipped rendering. The button looks exactly as before. If you run into a flipped button again, please let us know — it would mean the cause lies elsewhere.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove the quarantine attributes (only needed on the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.49 - 2026-08-25

### RU

#### Что изменилось

- Виджет показывает встречи из календарей, которые Mac уже синхронизирует, — Google, iCloud, локальные. Добавьте такой аккаунт в настройках, и встречи появятся рядом с встречами из OWA, вместе со ссылкой на звонок, если она есть в описании. Эти календари доступны только для чтения: ответить на приглашение и создать встречу можно в аккаунте OWA. При первом запуске после обновления macOS спросит доступ к Календарю — без него системные календари прочитать нельзя; если вы пользуетесь только OWA, разрешение не требуется. Система может переспросить после следующего обновления приложения — достаточно подтвердить снова.
- Синхронизация устойчива к сбою отдельного аккаунта: если один календарь недоступен, встречи из остальных продолжают приходить и остаются на экране.
- Данные приложения на диске хранятся в зашифрованном виде: список аккаунтов, кэш встреч и история участников. Ключ шифрования лежит в связке ключей macOS.
- Учётные данные передаются только тому серверу, который вы настроили. Если вход перенаправляется на другой адрес, приложение спросит подтверждение — так же, как при доверии самоподписанному сертификату.
- Отдельное предупреждение при смене сертификата сервера. Если у сервера, которому вы уже доверились, сменился сертификат, приложение покажет прежний и новый отпечаток и спросит подтверждение, чтобы плановую замену можно было отличить от подмены соединения. В диалоге доверия теперь видно, кому и кем выдан сертификат и до какого числа он действует.
- Если список аккаунтов временно недоступен — например, приложение ещё не получило доступ к связке ключей, — оно прямо сообщает об этом и предлагает повторить, вместо пустого экрана.
- Многодневные встречи (отпуск, командировка, блок на неделю) показываются в днях и часах: «2 д 5 ч» в баннере и `2d` в меню-баре.
- Служебное: приложение подписывается с hardened runtime; диагностические журналы не содержат учётных данных и ответов сервера.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- The widget shows meetings from the calendars your Mac already syncs — Google, iCloud, local ones. Add such an account in settings and its meetings appear next to your OWA meetings, along with the join link when the description contains one. These calendars are read-only: replying to invitations and creating meetings happen in the OWA account. On the first launch after this update macOS asks for Calendar access — system calendars cannot be read without it; if you only use OWA, no permission is needed. The system may ask again after a later update — simply confirm it once more.
- Sync tolerates a single failing account: if one calendar is unavailable, meetings from the others keep arriving and stay on screen.
- App data on disk is stored encrypted: the account list, the meeting cache and the attendee history. The encryption key lives in the macOS Keychain.
- Credentials are sent only to the server you configured. If the sign-in is redirected to a different address, the app asks for confirmation — the same way it does when trusting a self-signed certificate.
- A distinct warning when a server certificate changes. If a server you already trusted presents a different certificate, the app shows both the old and the new fingerprint and asks for confirmation, so a planned replacement can be told apart from an intercepted connection. The trust dialog now also shows who the certificate was issued to, who issued it and when it expires.
- When the account list is temporarily unavailable — for example, the app has not been granted Keychain access yet — it says so and offers to retry, instead of showing an empty screen.
- Multi-day meetings (vacation, a trip, a week-long block) are shown in days and hours: "2 d 5 h" in the banner and `2d` in the menu bar.
- Under the hood: the app is signed with the hardened runtime, and diagnostic logs contain no credentials or server responses.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove the quarantine attributes (only needed on the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates install automatically via the "Install" button inside the app.

## v1.0.48 - 2026-08-11

### RU

#### Что изменилось

- Описание встречи больше не обрезается на 255 символах. Раньше запрос синхронизации отдавал только короткое превью, которое Exchange режет ровно на 255 символов, — повестка обрывалась на полуслове. Теперь при открытии карточки подгружается полный текст (тем же запросом, что и список участников, без лишнего похода в сеть).
- Повестка сохраняет структуру. Таблица с таймингом остаётся таблицей с колонками по содержимому, пункты списков — с маркерами и вложенностью, длинный пункт переносится с отступом и не читается как два разных. Служебная разметка письма (стили, переносы HTML, спецсимволы) больше не протекает в текст.
- Текст описания можно выделять и копировать, а ссылки на страницы с материалами стали кликабельными — открываются по клику, popover при этом закрывается. Открываются только `https`-ссылки.
- Список участников сворачивается. На встрече с сотнями приглашённых он больше не выдавливает повестку из карточки: видно количество, раскрывается по клику. Небольшие списки (до 8 человек) показываются сразу.
- Карточка встречи теперь по высоте содержимого, а не всегда во всю панель, и закрывается тремя способами: крестиком, кликом рядом с ней и по Esc. Esc без открытой карточки закрывает поиск, а если и его нет — сам popover.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Meeting descriptions are no longer cut at 255 characters. The sync request only ever returned a short preview, which Exchange truncates at exactly 255 characters, so agendas broke off mid-sentence. Opening a meeting now loads the full text — via the same request that fetches attendees, with no extra round trip.
- Agendas keep their structure. A timetable stays a table with content-sized columns, list items keep their markers and nesting, and a long item wraps with a hanging indent instead of reading as two separate items. The mail's own markup (stylesheets, HTML line wrapping, entities) no longer leaks into the text.
- Description text can be selected and copied, and links to reference pages are clickable — following one closes the popover. Only `https` links are opened.
- The attendee list collapses. On a meeting with hundreds of invitees it no longer pushes the agenda out of the card: the count stays visible and the list expands on click. Short lists (up to 8 people) are shown right away.
- The meeting card is now sized to its content instead of always filling the panel, and it closes three ways: the close button, a click beside it, and Esc. With no card open, Esc closes the search bar, and with neither open it closes the popover.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove the quarantine attributes (only needed on the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates install automatically via the “Install” button inside the app.

## v1.0.47 - 2026-07-06

### RU

#### Что изменилось

- Меню-бар: новый опциональный режим «умного статуса». Вместо словесной подписи смысл несут иконка, компактная подпись и пульсация: когда встреча идёт или вот-вот начнётся — видно, сколько осталось (иконка пульсирует за ≤2 минуты до старта и во время встречи); когда вы свободны — видно, когда следующая встреча (сегодня / завтра / позже). Детали (ссылка на звонок, число пересечений, «свободен до») перенесены в подсказку при наведении. Включается в настройках; прежние режимы отображения сохранены.
- Синхронизация: восстановлено подключение, когда сервер OWA отвечает `449 «Retry With»` на протухшую сессию (следствие перехода на единый вход). Приложение теперь распознаёт такой ответ как «сессия устарела», само переустанавливает соединение (заново проходит NTLM) и повторяет запрос — больше нет залипания на «Офлайн: кэш», а кнопка «Повторить» снова помогает. Устаревшая сессия при этом не путается с неверным паролем, поэтому учётная запись в домене не блокируется.
- Служебное: технический журнал `reminder.log` теперь ротируется по 2 МБ — в долгих сеансах он больше не разрастается до десятков мегабайт.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Menu bar: new optional “smart status” mode. Instead of a worded label, meaning is carried by an icon, a compact label, and a pulse: when a meeting is running or about to start you see how long is left (the icon pulses within 2 minutes of the start and during the meeting); when you're free you see when the next meeting is (today / tomorrow / later). Finer details (call link, number of overlaps, “free until”) moved into the hover tooltip. Toggle it in Settings; the previous display modes are still available.
- Sync: restored connectivity when the OWA server answers `449 “Retry With”` to a stale session (a side effect of the single sign-on move). The app now recognizes this as “session expired,” re-establishes the connection on its own (re-runs NTLM) and retries the request — no more getting stuck on “Offline: cache,” and the “Retry” button works again. A stale session is no longer mistaken for a wrong password, so the domain account isn't locked out.
- Housekeeping: the internal `reminder.log` trace now rotates at 2 MB — it no longer grows to tens of megabytes during long sessions.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove the quarantine attributes (only needed on the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates install automatically via the “Install” button inside the app.

## v1.0.46 - 2026-07-01

### RU

#### Что изменилось

- Синхронизация: восстановлена работа после перехода OWA на единый вход (SSO). Сервер теперь запрашивает интегрированную аутентификацию Windows (NTLM/Negotiate) вместо веб-формы логина — приложение это поддерживает и снова подключается к календарю.
- Учётная запись указывается в формате `ДОМЕН\логин` (например, `MOSCOW\U_12345`), пароль — тот же, что для входа в ПК. Если у вас уже сохранён такой логин, менять ничего не нужно.
- Точнее определяется реальный неверный пароль: отказ при NTLM-рукопожатии теперь отличается от обрыва сети (выключенный VPN по-прежнему показывает «Не удалось подключиться к серверу», а не «Неверный пароль»).

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Sync: restored access after OWA moved to single sign-on (SSO). The server now requests Integrated Windows Authentication (NTLM/Negotiate) instead of a web logon form — the app supports this and connects to the calendar again.
- The account is entered as `DOMAIN\login` (for example `MOSCOW\U_12345`), with the same password you use to sign in to your PC. If you already have such a login saved, nothing needs to change.
- More accurate detection of a genuinely wrong password: an NTLM handshake rejection is now told apart from a network drop (with the VPN off you still get “Could not connect to the server”, not “Invalid password”).

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (only needed on the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates install automatically via the “Install” button inside the app.

## v1.0.45 - 2026-06-30

### RU

#### Что изменилось

- Настройки: добавлен выбор часового пояса отображения календаря. Можно оставить «Системный» (как в macOS) либо выбрать пояс из списка РФ (UTC+2…+12). По умолчанию — Москва, поведение текущих пользователей не меняется. Смена пояса применяется без перезапуска.
- Синхронизация: больше нет ложного «Неверный пароль», когда сервер OWA недоступен (например, выключен VPN). Теперь приложение отличает настоящую страницу входа OWA от ответов 404/5xx и показывает понятное сообщение «Не удалось подключиться к серверу».
- Синхронизация: авто-восстановление после ошибки аутентификации. Блокировка ставится не с первой ошибки, а после двух подряд (переживает кратковременные сбои сессии), снимается авто-пробой раз в 30 минут, а в футере появилась кнопка «Повторить» — можно разблокировать вручную без повторного ввода пароля.
- Меню-бар: при проблемах (ошибка входа, сертификат, сбой синхронизации) иконка показывает значок-предупреждение, а во всплывающей подсказке — текст ошибки.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Settings: added a calendar display time zone picker. Keep “System” (follows macOS) or choose a zone from the Russia list (UTC+2…+12). Default is Moscow, so current behavior is unchanged. Changing the zone applies without a restart.
- Sync: no more false “Invalid password” when the OWA server is unreachable (e.g. VPN is off). The app now distinguishes a real OWA logon page from 404/5xx responses and shows a clear “Could not connect to the server” message.
- Sync: auto-recovery after an authentication error. The block is no longer triggered by a single failure but after two in a row (survives transient session blips), clears itself via an auto-probe every 30 minutes, and a “Retry” button in the footer lets you unblock manually without re-entering the password.
- Menu bar: on problems (auth error, certificate, sync failure) the icon shows a warning badge and the tooltip shows the error text.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (only needed on the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates install automatically via the “Install” button inside the app.

## v1.0.44 - 2026-06-16

### RU

#### Что изменилось

- Создание встреч: выбор длительности — пресеты 30 мин / 1 ч / 1.5 ч / 2 ч. Поиск свободных слотов и грид занятости теперь учитывают выбранную длительность: клик по ячейке выделяет окно нужной длины в пределах непрерывного свободного промежутка (не захватывая занятые соседние ячейки и не вылезая за конец дня); слишком короткие свободные «дырки» приглушаются; после смены длительности показывается предупреждение, если выбранный слот стал занят.
- Создание встреч: исправлена подсветка выбранного предложенного слота — радио-кнопка в списках «Лучшие варианты» и доступных слотов теперь корректно отмечает выбор.
- Настройки: окно настроек отображается в Доке, пока открыто (иконка остаётся, если параллельно открыто окно создания встречи).
- Настройки: окно редактирования аккаунта больше не открывается повторно пустым после закрытия; после системного запроса доступа к Keychain окно настроек возвращается на передний план.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Create meeting: meeting duration picker — presets 30 min / 1 h / 1.5 h / 2 h. Free-slot search and the availability grid now honor the selected duration: clicking a cell selects a window of the chosen length within a continuous free gap (without grabbing busy neighbors or spilling past the end of day); free gaps too short to fit are dimmed; a warning appears if the selected slot becomes busy after changing the duration.
- Create meeting: fixed highlighting of the selected suggested slot — the radio button in the “Best options” and available-slots lists now marks the selection correctly.
- Settings: the settings window now appears in the Dock while open (the icon stays if the create-meeting window is also open).
- Settings: the account edit sheet no longer reopens empty after closing; the settings window returns to the foreground after the system Keychain access prompt.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.43 - 2026-06-16

### RU

#### Что изменилось

- Popover: настраиваемый размер окна — три пресета (компактный/средний/большой). Быстрое переключение из футера (применяется сразу) и из настроек (по кнопке «Сохранить»). Выбор запоминается между запусками.
- Окно деталей встречи: список участников.
- Автообновление: окна Sparkle теперь поднимаются на передний план.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Popover: adjustable window size — three presets (compact/medium/large). Switch quickly from the footer (applied immediately) or from Settings (on Save). The choice persists across launches.
- Meeting detail window: attendee list.
- Auto-update: Sparkle windows are now brought to the foreground.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.42 - 2026-06-05

### RU

#### Что изменилось

- Popover: поиск встреч по названию, организатору, участникам, локации и описанию среди уже загруженных событий (окно синхронизации −7…+30 дней); результаты сгруппированы по дням, компактная кнопка подключения.
- Безопасность: строгая проверка TLS-сертификатов с per-host pinning; недоверенный сертификат — явный промпт «доверять серверу» вместо молчаливого сбоя; только HTTPS; миграция legacy `http://` аккаунтов на `https://`; защита join-ссылок от небезопасных схем; усиленное хранение паролей в Keychain.
- Настройки: удаление аккаунта через кнопку корзины и контекстное меню с подтверждением.
- Создание встреч: исправлено зависание в плейсхолдере «Подбираем свободные слоты…» при открытии окна без участников.
- OWA/EWS: автоматический повтор запроса при обрыве устаревшего HTTP keep-alive при создании встречи и RSVP (Accept/Decline/Tentative).
- Статус синхронизации: относительные подписи («только что», «N минут назад», «N часов назад»).

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Popover: search meetings by title, organizer, attendees, location, and description among already loaded events (sync window −7…+30 days); results grouped by day with a compact join button.
- Security: strict TLS certificate validation with per-host pinning; untrusted certificates show an explicit “trust this server” prompt instead of failing silently; HTTPS only; legacy `http://` accounts migrated to `https://`; join URLs blocked from unsafe schemes; hardened Keychain credential storage.
- Settings: delete accounts via trash button and context menu with confirmation.
- Create meeting: fixed hanging on the “Finding free slots…” placeholder when opening the window without attendees.
- OWA/EWS: automatic retry when a stale HTTP keep-alive drops the connection during meeting creation and RSVP (Accept/Decline/Tentative).
- Sync status: relative time labels (just now, N minutes ago, N hours ago).

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.41 - 2026-06-01

### RU

#### Что изменилось

- Popover: события на весь день вынесены в закреплённую шапку над таймлайном — они больше не занимают колонки пересечений и не вытесняют короткие встречи; при четырёх и более all-day доступен горизонтальный скролл.
- Глобальный хоткей **Ctrl+Option+J** для подключения к текущей или начинающейся в ближайшие 2 минуты встрече из любого приложения; при нескольких подходящих встречах показывается компактный выбор; переключатель в настройках.
- Релизная сборка — universal binary (**Apple Silicon и Intel**); локальная dev-сборка по-прежнему нативная для скорости.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Popover: all-day events moved to a sticky header above the timeline — they no longer participate in overlap columns or crowd out short meetings; horizontal scroll when there are four or more all-day events.
- Global hotkey **Ctrl+Option+J** to join the current meeting or one starting within the next 2 minutes from any app; compact picker when multiple meetings qualify; toggle in Settings.
- Release builds ship as a universal binary (**Apple Silicon and Intel**); local dev builds remain native for speed.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.40 - 2026-05-25

### RU

#### Что изменилось

- Исправлена позиция баннера-напоминания на мультимониторных конфигурациях: уведомление теперь корректно появляется на экране, ближайшем к курсору, даже если мониторы разного разрешения или высоты.
- Fallback-логика «ближайшего экрана» для случаев, когда курсор оказывается на стыке мониторов или ровно на границе frame.
- Исправлена анимация появления панели: fade-in вместо slide-in при первом показе, чтобы macOS не перетаскивал окно на соседний монитор.
- Тесты: покрытие `nearestScreenIndex`, `distanceSquared` и edge-кейсов мультимониторных конфигураций.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Fixed notification banner positioning on multi-monitor setups: the banner now correctly appears on the screen nearest to the cursor, even when monitors have different resolutions or heights.
- Added nearest-screen fallback for cases when the cursor lands in the gap between monitors or exactly on a frame boundary.
- Fixed panel animation: fade-in instead of slide-in on first appearance to prevent macOS from moving the panel to a wrong monitor.
- Tests: coverage for `nearestScreenIndex`, `distanceSquared`, and multi-monitor edge cases.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.39 - 2026-05-22

### RU

#### Что изменилось

- Popover: навигация по дням расширена до 30 дней вперёд — доступны все дни, которые уже синхронизированы (-7…+30), а не только ближайшая неделя.
- Создание встреч: можно забронировать своё время без участников (self-only); грид занятости и кликабельные слоты работают только по вашему календарю.
- Создание встреч: исправлен тултип с устаревшей занятостью необязательных участников при переключении недели; hover показывает все перекрывающиеся события в ячейке.
- Тесты: регрессии для self-only грида, навигации по неделям и SOAP CreateItem (SendToNone, без пустого RequiredAttendees).

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Popover: day navigation extended to 30 days ahead — all days already synced (-7…+30) are browsable, not just the nearest week.
- Create meeting: book your own time without attendees (self-only); availability grid and clickable slots use only your calendar.
- Create meeting: fixed tooltip showing stale optional-attendee busy state after week navigation; hover lists all overlapping events in a cell.
- Tests: regressions for self-only grid, week navigation, and SOAP CreateItem (SendToNone, omit empty RequiredAttendees).

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.38 - 2026-05-22

### RU

#### Что изменилось

- Исправлен краш при открытии настроек на macOS Sequoia: поднятие окон при Cmd+Tab ограничено только окном создания встречи; UI переназначения горячих клавиш в настройках временно отключён (шорткат Ctrl+Opt+N по-прежнему работает).
- Создание встреч: в тултипе ячейки сетки показывается занятость опциональных участников отдельной секцией; исправлено позиционирование выпадающего списка участников.
- Диагностика: always-on лог жизненного цикла в Application Support, пункт «Скопировать диагностику» в контекстном меню иконки; инструкции в README и INSTALL.
- Тесты: покрытие `shouldRaiseWindow` и инвариантов optional-статусов в cell matrix.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Fixed Settings crash on macOS Sequoia: window raise on Cmd+Tab is scoped to the create-meeting window only; keyboard shortcut rebinding UI in Settings is temporarily disabled (default Ctrl+Opt+N still works).
- Create meeting: cell tooltip shows optional attendee busy status in a separate section; attendee dropdown positioning and hit-testing fixed.
- Diagnostics: always-on lifecycle log in Application Support, **Copy diagnostics** in the menu bar icon context menu; docs in README and INSTALL.
- Tests: coverage for `shouldRaiseWindow` and optional-status invariants in the cell matrix.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.37 - 2026-05-21

### RU

#### Что изменилось

- Создание встреч: новое окно с поиском участников (FindPeople), сеткой занятости, подсказками свободных слотов и созданием через OWA/EWS.
- Форма встречи: обязательные и необязательные участники, поле «Расположение» с историей, выбор даты/времени, изменяемый размер окна, overlay после успешного создания.
- Сетка занятости: цветовая легенда, объединение многочасовых свободных слотов, занятость организатора, навигация по неделям.
- Popover: просмотр календаря до 7 дней назад.
- Настройки: выбор темы приложения (светлая/тёмная/системная), позиция баннера уведомлений на экране.
- OWA: защита от рекурсии при 401, обработка блокировки AD, фильтрация прошедших слотов; RSVP и синхронизация стабильнее при смене пароля.
- Исправления UI: смещение выбора слота на +30 мин, таймзона overlay, наезд легенды на грид, поднятие окон на передний план при Cmd+Tab.
- DEBUG-логи перенесены из `/tmp` в Application Support.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Create meeting: new window with attendee search (FindPeople), availability grid, free-slot suggestions, and meeting creation via OWA/EWS.
- Meeting form: required/optional attendees, location field with history, date/time pickers, resizable window, success overlay with countdown.
- Availability grid: color legend, merged multi-hour free slots, organizer busy state, week navigation.
- Popover: browse calendar up to 7 days in the past.
- Settings: app theme (light/dark/system), on-screen notification banner position.
- OWA: 401 recursion guard, AD lockout handling, past-slot filtering; more stable sync and notifications after password changes.
- UI fixes: +30 min slot selection offset, timezone overlay, legend/grid overlap, bring windows to front on Cmd+Tab activation.
- DEBUG logs moved from `/tmp` to Application Support.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.36 - 2026-05-13

### RU

#### Что изменилось

- Меню-бар: режимы отображения и форматирование статуса/обратного отсчёта до ближайшей встречи (настраивается в настройках).
- OWA: ответы на приглашения (RSVP) и отображение вашего ответа в карточке и деталях встречи.
- Напоминания: исправлено появление дублирующих панелей; RSVP выполняется через EWS SOAP для большей совместимости с Exchange.
- Таймлайн: опция приглушения прошедших встреч и правки вёрстки карточек.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Menu bar: display modes and status/countdown formatting for the next meeting (configurable in Settings).
- OWA: meeting RSVP and showing your response in the row and meeting details.
- Reminders: fixed duplicate reminder panels; RSVP uses EWS SOAP for better Exchange compatibility.
- Timeline: optional dimming of past meetings and layout fixes for meeting cards.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.35 - 2026-05-07

### RU

#### Что изменилось

- Повторно выпущен релиз с новым build-number для Sparkle, чтобы обновление корректно предлагалось пользователям на `v1.0.33`.
- Сохранено поведение `v1.0.34`: при скрытии/закрытии popover открытые детали встречи сбрасываются и не восстанавливаются при следующем открытии.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Re-released with a new Sparkle build number so the update is correctly offered to users on `v1.0.33`.
- Keeps the `v1.0.34` behavior: opened meeting details are reset when the popover/app is hidden or closed and do not reopen automatically.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.34 - 2026-05-07

### RU

#### Что изменилось

- Исправлено поведение popover: при скрытии/закрытии приложения теперь сбрасывается открытая панель деталей встречи и при следующем открытии она не восстанавливается.
- Добавлены регрессионные тесты для логики сброса деталей встречи при скрытии popover.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Fixed popover behavior: when the app/popover is hidden or closed, the opened meeting details panel is now reset and does not reappear on the next open.
- Added regression tests for the meeting-detail reset behavior on popover hide.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.33 - 2026-05-07

### RU

#### Что изменилось

- Технический релиз для публикации новой подписанной сборки и обновления канала Sparkle.
- Функциональные изменения приложения отсутствуют по сравнению с `v1.0.32`.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Technical release to publish a new signed build and refresh the Sparkle update channel metadata.
- No functional app changes are included compared to `v1.0.32`.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.32 - 2026-05-07

### RU

#### Что изменилось

- Стабилизирована логика напоминаний: улучшены пересчет и пересоздание локальных уведомлений при изменениях встреч и повторных синках.
- Улучшена локализация напоминаний и связанных системных сообщений, чтобы текст уведомлений корректнее соответствовал выбранному языку.
- Обновлены тесты офлайн-синхронизации календаря для защиты сценариев с задержкой сети и перестроением расписания напоминаний.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Stabilized reminder logic by improving local notification recalculation and rescheduling after meeting changes and follow-up syncs.
- Improved reminder localization and related system-facing messages so notification text better matches the selected app language.
- Updated offline calendar sync tests to protect delayed-network and reminder-rescheduling scenarios from regressions.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.31 - 2026-05-07

### RU

#### Что изменилось

- Улучшен countdown в menubar: минуты до ближайшей встречи теперь округляются вверх (например, `1:01` → `2m`) и корректно обрабатываются граничные значения.
- Добавлены unit-тесты на форматирование countdown для защиты от регрессий.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Improved the menu bar countdown: minutes until the next meeting now round up (e.g. `1:01` → `2m`) and edge cases are handled correctly.
- Added unit tests for countdown formatting to prevent regressions.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.30 - 2026-05-07

### RU

#### Что изменилось

- Обновлена документация проекта: добавлен `DEVELOPMENT.md` с рабочими процессами разработки и поддержкой агентов.
- Улучшен `README.md`: актуализировано описание приложения и добавлены новые визуальные материалы для GitHub-страницы проекта.
- Добавлены графические ассеты для репозитория (`readme-hero` и social preview), чтобы упростить онбординг и навигацию по проекту.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Updated project docs: added `DEVELOPMENT.md` with day-to-day development workflows and agent guidance.
- Improved `README.md` with refreshed app description and new visual assets for the GitHub project page.
- Added repository image assets (`readme-hero` and social preview) to make onboarding and project navigation clearer.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.29 - 2026-05-06

### RU

#### Что изменилось

- Исправлен релизный сценарий Sparkle: appcast теперь генерируется официальным `generate_appcast`, что устраняет ошибки чтения обновления в клиенте.
- Подготовлен корректный повторный релиз после `v1.0.28`, чтобы у обновления был новый build number и оно гарантированно определялось из `v1.0.27`.
- Актуализированы агентские и пользовательские инструкции по установке/обновлению под новый auto-update flow.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Fixed Sparkle release packaging: appcast is now generated via the official `generate_appcast` tool, which resolves update metadata parsing failures in clients.
- Prepared a correct follow-up release after `v1.0.28` so the update has a new build number and is reliably detected from `v1.0.27`.
- Updated agent/user installation and update instructions for the new auto-update flow.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.28 - 2026-05-06

### RU

#### Что изменилось

- Добавлен in-app автоапдейтер на базе Sparkle 2 с подписью релизных артефактов EdDSA.
- Обновлен релизный пайплайн: теперь `make release-package` формирует подписанный `OWAWidget-v<version>-macos.zip` и `appcast.xml` для автообновлений.
- Обновлены интерфейс и локализация раздела обновлений: кнопка «Установить» запускает установку новой версии в один клик.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты (нужно только при первой установке):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. Все последующие обновления устанавливаются автоматически через кнопку «Установить» внутри приложения.

### EN

#### What's Changed

- Added Sparkle 2 based in-app auto-updater with EdDSA-signed release artifacts.
- Updated the release pipeline: `make release-package` now produces a signed `OWAWidget-v<version>-macos.zip` and `appcast.xml` for automatic updates.
- Updated update UI and localization: the new **Install** action applies the latest version in one click.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes (required only for the first install):

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

3. All subsequent updates are installed automatically via the in-app **Install** button.

## v1.0.27 - 2026-05-06

### RU

#### Что изменилось

- Обновлена иконка приложения во всех размерах macOS-бандла; мастер-исходник переведен на PNG.
- Улучшена логика напоминаний и агрегации уведомлений для встреч, включая обновления в `MeetingReminderShared` и `NotificationService`.
- Обновлены тесты расписания напоминаний и агрегации уведомлений для проверки нового поведения.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты:

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

### EN

#### What's Changed

- Updated the app icon across all macOS bundle sizes; the master source was switched to PNG.
- Improved meeting reminder and notification aggregation logic, including updates in `MeetingReminderShared` and `NotificationService`.
- Updated reminder scheduling and notification aggregation tests to validate the new behavior.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes:

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

## v1.0.26 - 2026-05-06

### RU

#### Что изменилось

- Технический релиз: обновлены версия и релизные метаданные для публикации нового дистрибутива.
- Функциональные изменения приложения отсутствуют по сравнению с `v1.0.25`.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты:

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

### EN

#### What's Changed

- Technical release: version and release metadata were updated to publish a new distribution package.
- No functional app changes are included compared to `v1.0.25`.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes:

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

## v1.0.25 - 2026-05-06

### RU

#### Что изменилось

- Добавлен индикатор доступной новой версии в popover с проверкой релизов GitHub каждые 6 часов.
- В плашке обновления доступны действия «Открыть релиз» и «Пропустить эту версию».
- В Preferences добавлен раздел обновлений: автопроверка и ручная кнопка «Проверить сейчас».

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты:

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

### EN

#### What's Changed

- Added a new-version indicator in the popover with GitHub release checks every 6 hours.
- Added “View release” and “Skip this version” actions in the update banner.
- Added an Updates section in Preferences with automatic checks and a manual “Check now” action.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes:

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

## v1.0.24 - 2026-05-06

### RU

#### Что изменилось

- Добавлен пассивный индикатор обновлений: приложение проверяет GitHub Releases раз в 6 часов и показывает плашку о доступной новой версии в popover.
- В плашке доступны действия: открыть страницу релиза и пропустить конкретную версию до выхода следующей.
- В Preferences добавлен раздел обновлений: переключатель автопроверки и кнопка «Проверить сейчас».
- Добавлены локализации RU/EN для нового UI обновлений и тесты сравнения версий для проверки логики определения «новее/старее».

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты:

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

### EN

#### What's Changed

- Added a passive update indicator: the app checks GitHub Releases every 6 hours and shows a banner in the popover when a newer version is available.
- The banner now supports opening the release page and skipping a specific version until a newer one is published.
- Added an Updates section in Preferences with an automatic-check toggle and a “Check now” action.
- Added RU/EN localization strings for the new update UI and version-comparison tests to validate newer/older detection logic.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes:

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

## v1.0.23 - 2026-05-06

### RU

#### Что изменилось

- Добавлен двуязычный формат release notes с обязательными секциями `RU` и `EN` для каждой версии.
- Обновлены правила релизного процесса: структура заметок и install-инструкция теперь обязательны на двух языках.
- Добавлена автоматическая валидация `RELEASE_NOTES.md` перед упаковкой релиза, чтобы отлавливать ошибки формата до публикации.

#### Установка

1. Переместите `OWAWidget.app` в `/Applications`.
2. Снимите quarantine-атрибуты:

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```

### EN

#### What's Changed

- Added a bilingual release notes format with mandatory `RU` and `EN` sections for each version.
- Updated release workflow rules to require note structure and installation instructions in both languages.
- Added automatic `RELEASE_NOTES.md` validation before packaging so formatting issues are caught before publishing.

#### Installation

1. Move `OWAWidget.app` to `/Applications`.
2. Remove quarantine attributes:

```bash
xattr -dr com.apple.quarantine /Applications/OWAWidget.app
```
