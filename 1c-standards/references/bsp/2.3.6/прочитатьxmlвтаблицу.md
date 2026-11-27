Источник: https://its.1c.ru/db/bsp23doc (БСП 2.3.6)
Раздел: Глава 4. Программный интерфейс / Базовая функциональность / Интерфейс

# ПрочитатьXMLВТаблицу

```bsl
 Преобразует текст формата XML в таблицу значений,
 при этом колонки таблицы формируются на основе описания в XML.
```

Синтаксис

```bsl
 Функция ПрочитатьXMLВТаблицу(Знач XML) Экспорт
```

Параметры

```bsl
  XML     - текст в формате XML или ЧтениеXML.
 Схема XML:
 <?xml version="1.0" encoding="utf-8"?>
  <xs:schema attributeFormDefault="unqualified" elementFormDefault="qualified" xmlns:xs="http:www.w3.org/2001/XMLSchema">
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
 Примеры XML-файлов см. в демонстрационной конфигурации.
 Пример использования:
   КлассификаторТаблица = ПрочитатьXMLВТаблицу(
     Справочники.Валюты.ПолучитьМакет("ОбщероссийскийКлассификаторВалют").ПолучитьТекст()).Данные;
```

Возвращаемое значение

```bsl
  Структура - с полями 
    * ИмяТаблицы - Строка
    * Данные - ТаблицаЗначений.
```

Пример вызова

```bsl
 Результат = ОбщегоНазначения.ПрочитатьXMLВТаблицу(XML)
```

Доступность

```bsl
 Сервер, Толстый клиент, Внешнее соединение
```
