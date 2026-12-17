/* =====================================================================
   01_reporting_views.sql
   Skema reporting: logika bisnis ada di SQL, Power BI/Python hanya membaca view.

   Definisi metrik:
   - NetRevenue = ExtendedPrice - TaxAmount (revenue tanpa pajak)
     * Verifikasi dulu dengan P3 di 00_profiling.sql. Jika ExtendedPrice
       ternyata TIDAK termasuk pajak, ganti menjadi: il.ExtendedPrice.
   - Margin = SUM(LineProfit) / SUM(NetRevenue)
   Grain:
   - vw_sales_lines        : 1 baris = 1 invoice line
   - vw_order_fulfillment  : 1 baris = 1 order
   ===================================================================== */
USE WideWorldImporters;
GO

IF SCHEMA_ID('reporting') IS NULL EXEC('CREATE SCHEMA reporting');
GO

CREATE OR ALTER VIEW reporting.vw_sales_lines AS
SELECT
    il.InvoiceLineID,
    i.InvoiceID,
    i.OrderID,
    i.InvoiceDate,
    YEAR(i.InvoiceDate)  AS InvoiceYear,
    MONTH(i.InvoiceDate) AS InvoiceMonth,
    DATEFROMPARTS(YEAR(i.InvoiceDate), MONTH(i.InvoiceDate), 1) AS InvoiceMonthStart,
    i.IsCreditNote,
    c.CustomerID,
    c.CustomerName,
    cc.CustomerCategoryName,
    bg.BuyingGroupName,
    ci.CityName,
    sp.StateProvinceName,
    sp.SalesTerritory,
    co.CountryName,
    dm.DeliveryMethodName,
    p.FullName AS SalespersonName,
    si.StockItemID,
    si.StockItemName,
    si.Brand,
    il.Quantity,
    il.UnitPrice,
    il.TaxAmount,
    il.ExtendedPrice,
    il.ExtendedPrice - il.TaxAmount AS NetRevenue,
    il.LineProfit
FROM Sales.InvoiceLines il
JOIN Sales.Invoices i             ON i.InvoiceID = il.InvoiceID
JOIN Sales.Customers c            ON c.CustomerID = i.CustomerID
JOIN Sales.CustomerCategories cc  ON cc.CustomerCategoryID = c.CustomerCategoryID
LEFT JOIN Sales.BuyingGroups bg   ON bg.BuyingGroupID = c.BuyingGroupID
JOIN Application.Cities ci        ON ci.CityID = c.DeliveryCityID
JOIN Application.StateProvinces sp ON sp.StateProvinceID = ci.StateProvinceID
JOIN Application.Countries co     ON co.CountryID = sp.CountryID
JOIN Application.DeliveryMethods dm ON dm.DeliveryMethodID = i.DeliveryMethodID
JOIN Application.People p         ON p.PersonID = i.SalespersonPersonID
JOIN Warehouse.StockItems si      ON si.StockItemID = il.StockItemID;
GO

-- Catatan: grup stok (Warehouse.StockGroups) sengaja TIDAK di-JOIN ke view ini.
-- Satu produk bisa masuk beberapa grup, sehingga JOIN akan menggandakan revenue.
CREATE OR ALTER VIEW reporting.vw_order_fulfillment AS
WITH ol AS (
    SELECT OrderID,
           COUNT(*)             AS LineCount,
           SUM(Quantity)        AS OrderedQty,
           SUM(PickedQuantity)  AS PickedQty
    FROM Sales.OrderLines
    GROUP BY OrderID
),
inv AS (
    SELECT i.InvoiceID, i.OrderID, i.InvoiceDate, i.DeliveryMethodID, i.ConfirmedDeliveryTime,
           ROW_NUMBER() OVER (PARTITION BY i.OrderID ORDER BY i.InvoiceID) AS rn,
           COUNT(*)     OVER (PARTITION BY i.OrderID)                      AS InvoiceCount
    FROM Sales.Invoices i
    WHERE i.IsCreditNote = 0
)
SELECT
    o.OrderID,
    o.CustomerID,
    o.SalespersonPersonID,
    o.OrderDate,
    o.ExpectedDeliveryDate,
    o.BackorderOrderID,
    ol.LineCount,
    ol.OrderedQty,
    ol.PickedQty,
    inv.InvoiceID,
    inv.InvoiceCount,
    inv.InvoiceDate,
    inv.ConfirmedDeliveryTime,
    dm.DeliveryMethodName,
    DATEDIFF(DAY, o.OrderDate, inv.InvoiceDate) AS DaysOrderToInvoice,
    DATEDIFF(DAY, o.ExpectedDeliveryDate, CAST(inv.ConfirmedDeliveryTime AS date)) AS DaysVsExpected,
    CASE
        WHEN inv.InvoiceID IS NULL                  THEN 'No invoice'
        WHEN inv.ConfirmedDeliveryTime IS NULL      THEN 'Delivery not confirmed'
        WHEN CAST(inv.ConfirmedDeliveryTime AS date) > o.ExpectedDeliveryDate THEN 'Late'
        ELSE 'On time'
    END AS DeliveryStatus
FROM Sales.Orders o
JOIN ol ON ol.OrderID = o.OrderID
LEFT JOIN inv ON inv.OrderID = o.OrderID AND inv.rn = 1
LEFT JOIN Application.DeliveryMethods dm ON dm.DeliveryMethodID = inv.DeliveryMethodID;
GO