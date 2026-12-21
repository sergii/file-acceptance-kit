# Які файли можна додати

Проєкт для обговорення · [Процес і відповідальні](README.md) · [Повідомлення](#повідомлення)

Ліміти взято з профілів. Приклади тестів показують зв’язок із правилами. Результати виконання зберігаються окремо.

| Призначення | Розширення | На файл | За раз | Назва, байт UTF-8 | Видимість | AV обов’язковий |
| --- | --- | --- | --- | --- | --- | --- |
| Чек до витрати | jpg, jpeg, png, webp, pdf | 10 MiB | 10 | 200 | private | так |
| Публічна іконка компанії | jpg, jpeg, png, webp | 5 MiB | 1 | 255 | public | ні |
| Вхідний пакет імпорту | csv, zip | 50 MiB | 100 | 255 | private | так |

## Чек до витрати

**receipt_scan** · [private_document](../../profiles/private_document.toml) · web, mobile, api

- **Власник** · Команда витрат і фінанси
- **Доступ** · Автор витрати та уповноважені перевіряльники в межах компанії
- **Довга назва** · скоротити зі збереженням розширення
- **Видача** · завантаження як вкладення
- **Результат** · Фото у правильній орієнтації без GPS, прев’ю до 320 і 1200 px за довшою стороною без збільшення. Для PDF зберегти байти й показати першу сторінку окремо.
- **Строк** · Фінанси визначають початок відліку та строк за типом документа і країною. До погодження запуск заблоковано.
- **Приклади** · [FMT-001](../../cases/01_baseline_formats.toml), [FMT-004](../../cases/01_baseline_formats.toml), [FMT-006](../../cases/01_baseline_formats.toml), [FMT-007](../../cases/01_baseline_formats.toml), [FMT-009](../../cases/01_baseline_formats.toml), [FMT-010](../../cases/01_baseline_formats.toml), [FNAME-003](../../cases/02_filenames_encoding.toml), [SEC-006](../../cases/03_spoofing_security.toml), [SEC-007](../../cases/03_spoofing_security.toml), [SCALE-002](../../cases/05_boundaries_scale.toml), [SCALE-003](../../cases/05_boundaries_scale.toml), [SCALE-006](../../cases/05_boundaries_scale.toml), [LIFE-005](../../cases/06_lifecycle_authz.toml), [LIFE-006](../../cases/06_lifecycle_authz.toml), [LIFE-008](../../cases/06_lifecycle_authz.toml)

## Публічна іконка компанії

**brand_icon** · [public_image](../../profiles/public_image.toml) · web, mobile

- **Власник** · Команда профілю компанії
- **Доступ** · Адміністратор змінює, усі бачать опубліковане зображення
- **Довга назва** · відхилити
- **Видача** · дозволено показ без завантаження
- **Результат** · Квадратні версії 64, 128 і 512 px, прозорість збережено. Узгодити кадрування, для малих джерел показати попередження про якість.
- **Строк** · Поки іконку опубліковано. Після заміни відкликати старе посилання й очистити кеш та попередні версії за правилами видалення.
- **Приклади** · [FMT-001](../../cases/01_baseline_formats.toml), [FMT-002](../../cases/01_baseline_formats.toml), [FMT-003](../../cases/01_baseline_formats.toml), [FMT-004](../../cases/01_baseline_formats.toml), [SEC-006](../../cases/03_spoofing_security.toml), [SEC-008](../../cases/03_spoofing_security.toml), [SCALE-002](../../cases/05_boundaries_scale.toml), [SCALE-003](../../cases/05_boundaries_scale.toml), [LIFE-003](../../cases/06_lifecycle_authz.toml)

## Вхідний пакет імпорту

**import_source** · [bulk_import](../../profiles/bulk_import.toml) · web, api

- **Власник** · Команда імпорту
- **Доступ** · Оператор імпорту та призначений обробник у межах компанії
- **Довга назва** · відхилити
- **Видача** · завантаження як вкладення
- **Результат** · Валідовані рядки й окремий звіт про помилки. Не публікувати архів.
- **Строк** · Пропозиція для тимчасової копії без обов’язку зберігання. Через 24 год після завершення або скасування поставити на видалення. Імпортовані записи мають власні строки.
- **Приклади** · [FMT-005](../../cases/01_baseline_formats.toml), [FMT-008](../../cases/01_baseline_formats.toml), [FMT-011](../../cases/01_baseline_formats.toml), [CORR-005](../../cases/04_corruption_bombs.toml), [SCALE-002](../../cases/05_boundaries_scale.toml), [SCALE-003](../../cases/05_boundaries_scale.toml), [SCALE-007](../../cases/05_boundaries_scale.toml), [LIFE-006](../../cases/06_lifecycle_authz.toml)

## Повідомлення

Показуємо одну дію для поточної відмови. Внутрішні причини доступні лише команді. Приклади залежать від профілю.

| Ключ | Що бачить людина | Внутрішні причини | Приклади |
| --- | --- | --- | --- |
| file_too_large | Файл завеликий. Виберіть файл розміром до {max_size} включно. | file_limit_exceeded, stream_limit_exceeded | [SCALE-003](../../cases/05_boundaries_scale.toml) |
| unsupported_format | Підтримуються {formats}. Виберіть файл у відповідному форматі. | extension_not_allowed, extension_missing, mime_not_allowed | [FMT-004](../../cases/01_baseline_formats.toml), [FNAME-001](../../cases/02_filenames_encoding.toml), [FNAME-004](../../cases/02_filenames_encoding.toml) |
| file_unreadable | Файл порожній або пошкоджений. Збережіть його ще раз і повторіть спробу. | empty_file, truncated_stream, decode_failed | [CORR-001](../../cases/04_corruption_bombs.toml), [CORR-002](../../cases/04_corruption_bombs.toml), [CORR-003](../../cases/04_corruption_bombs.toml) |
| password_protected | Цей PDF захищено паролем. Якщо маєте дозвіл, надайте копію без пароля. | encrypted_pdf_unsupported | [FMT-007](../../cases/01_baseline_formats.toml) |
| file_rejected_security | Файл не пройшов перевірку безпеки. Виберіть інший файл або зверніться до підтримки. | content_mismatch, active_content, unsafe_path, disguised_extension, malware_detected, pixel_budget_exceeded, archive_limit_exceeded | [SEC-001](../../cases/03_spoofing_security.toml), [SEC-003](../../cases/03_spoofing_security.toml), [SEC-004](../../cases/03_spoofing_security.toml), [SEC-007](../../cases/03_spoofing_security.toml), [FNAME-007](../../cases/02_filenames_encoding.toml), [CORR-004](../../cases/04_corruption_bombs.toml), [CORR-005](../../cases/04_corruption_bombs.toml) |
| invalid_filename | Скоротіть назву або приберіть недопустимі символи. Збережіть розширення файлу. | filename_too_long, invalid_encoding, reserved_name | [FNAME-003](../../cases/02_filenames_encoding.toml), [FNAME-009](../../cases/02_filenames_encoding.toml) |
| too_many_files | Забагато файлів. Зменште їх кількість до {max_batch} і повторіть спробу. | batch_limit_exceeded | [SCALE-007](../../cases/05_boundaries_scale.toml) |
| upload_failed_retry | Не вдалося завершити завантаження. Перевірте статус файлу й повторіть спробу, якщо потрібно. | connection_lost, storage_timeout, processing_unavailable | [SCALE-006](../../cases/05_boundaries_scale.toml) |

## Мітки для пошуку

| Приклад | Мітки |
| --- | --- |
| [FMT-001](../../cases/01_baseline_formats.toml) | image, jpeg, rgb, minimal, valid |
| [FMT-006](../../cases/01_baseline_formats.toml) | image, jpeg, orientation-6, gps |
| [FMT-009](../../cases/01_baseline_formats.toml) | mobile, heic, heif |
| [FMT-010](../../cases/01_baseline_formats.toml) | print, jpeg, cmyk |
| [FMT-011](../../cases/01_baseline_formats.toml) | csv, windows-1252, iso-8859-1 |
| [SCALE-001](../../cases/05_boundaries_scale.toml) | size, limit-minus-one |
| [SCALE-002](../../cases/05_boundaries_scale.toml) | size, at-limit |
| [SCALE-003](../../cases/05_boundaries_scale.toml) | size, limit-plus-one |

Згенеровано з [призначень](../../config/file_slots.toml), [повідомлень](../../config/file_errors.toml) і [профілів](../../profiles). Оновлення через `bin/file-catalog --write`.
