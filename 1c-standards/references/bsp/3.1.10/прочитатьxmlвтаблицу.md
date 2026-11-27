Источник: https://its.1c.ru/db/bsp3110doc (БСП 3.1.10)
Раздел: Глава 4. Программный интерфейс / Базовая функциональность / Интерфейс / Данные

# ПрочитатьXMLВТаблицу

```bsl
 Преобразует текст указанного формата XML в таблицу значений,
 при этом колонки таблицы формируются на основе описания в XML.
 Схема XML:
 <?xml version="1.0" encoding="utf-8"?>
  <xs:schema attributeFormDefault="unqualified" elementFormDefault="qualified" xmlns:xs="http://www.w3.org/2001/XMLSchema">
   <xs:element name="Items">
    <xs:complexType>
     <xs:sequence>
      <xs:element maxOccurs="unbounded" name="Item">
       <xs:complexType>
        <xs:attribute name="Code" type="xs:integer" use="required" />
        <xs:attribute name="Name" type="xs:string" use="required" />
        <xs:attribute name="Socr" type="xs:string" use="required" />
        <xs:attribute name="Index" type="xs:string" use="required" />
       </xs:complexType>
      </xs:element>
     </xs:sequence>
    <xs:attribute name="Description" type="xs:string" use="required" />
    <xs:attribute name="Columns" type="xs:string" use="required" />
   </xs:complexType>
  </xs:element>
 </xs:schema>
```

Синтаксис

```bsl
 Функция ПрочитатьXMLВТаблицу(Знач XML) Экспорт
```

Параметры

```bsl
  XML - Строка
      - ЧтениеXML - текст в формате XML или ЧтениеXML.
```

Возвращаемое значение

```bsl
  Структура:
   * ИмяТаблицы - Строка          - имя таблицы.
   * Данные     - ТаблицаЗначений - преобразованная из XML таблица.
```

Пример вызова

```bsl
   КлассификаторТаблица = ОбщегоНазначения.ПрочитатьXMLВТаблицу(
     Обработки.ЗагрузкаКурсовВалют.ПолучитьМакет("ОбщероссийскийКлассификаторВалют").ПолучитьТекст()).Данные;
```

Доступность

```bsl
 Сервер, Толстый клиент, Внешнее соединение
```
