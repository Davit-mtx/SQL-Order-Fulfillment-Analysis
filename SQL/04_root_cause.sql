/* =====================================================================
   04_root_cause.sql
   Mencari penyebab temuan dari 03_followup_investigations.sql:
     - 3.080 dari 3.085 order tanpa invoice adalah backorder yang tidak pernah dipenuhi
     - keterlambatan 8+ hari dan outlier sampai 1.114 hari
   Prasyarat: 01_reporting_views.sql sudah dijalankan.
   Jalankan per query (blok lalu F5) agar semua baris hasil terlihat.
   ===================================================================== */
USE WideWorldImporters;
GO

-- F4. Apakah keterlambatan terkonsentrasi di order backorder?
WITH f AS (
    SELECT v.*,
           CASE WHEN EXISTS (SELECT 1 FROM Sales.Orders b WHERE b.BackorderOrderID = v.OrderID)
                THEN 'Backorder order' ELSE 'Regular order' END AS OrderType
    FROM reporting.vw_order_fulfillment v
)
SELECT OrderType,
       COUNT(*)                                                       AS DeliveredOrders,
       SUM(CASE WHEN DeliveryStatus = 'Late' THEN 1 ELSE 0 END)       AS LateOrders,
       SUM(CASE WHEN DeliveryStatus = 'Late' THEN 1 ELSE 0 END) * 1.0 / COUNT(*) AS LateRate,
       SUM(CASE WHEN DaysVsExpected >= 8 THEN 1 ELSE 0 END)           AS Late8Plus,
       MAX(DaysVsExpected)                                            AS MaxDaysLate
FROM f
WHERE DeliveryStatus IN ('On time', 'Late')
GROUP BY OrderType
ORDER BY OrderType;

-- F5. Produk di balik order yang tidak pernah ditagih (indikasi stockout)
SELECT TOP 15 si.StockItemName,
       COUNT(DISTINCT o.OrderID)         AS UnfulfilledOrders,
       SUM(ol.Quantity)                  AS OrderedQty,
       SUM(ol.Quantity * ol.UnitPrice)   AS PotentialRevenueExTax
FROM Sales.Orders o
JOIN Sales.OrderLines ol       ON ol.OrderID = o.OrderID
JOIN Warehouse.StockItems si   ON si.StockItemID = ol.StockItemID
WHERE NOT EXISTS (SELECT 1 FROM Sales.Invoices i WHERE i.OrderID = o.OrderID)
GROUP BY si.StockItemName
ORDER BY PotentialRevenueExTax DESC;

-- F6. Tren backorder: berapa yang tidak pernah dipenuhi, per tahun pembuatan backorder
SELECT YEAR(b.OrderDate) AS BackorderYear,
       COUNT(*)          AS Backorders,
       SUM(CASE WHEN i.InvoiceID IS NULL THEN 1 ELSE 0 END)       AS NeverInvoiced,
       SUM(CASE WHEN i.InvoiceID IS NULL THEN 1 ELSE 0 END) * 1.0 / COUNT(*) AS NeverInvoicedRate
FROM Sales.Orders b
LEFT JOIN Sales.Invoices i ON i.OrderID = b.OrderID
WHERE EXISTS (SELECT 1 FROM Sales.Orders o WHERE o.BackorderOrderID = b.OrderID)
GROUP BY YEAR(b.OrderDate)
ORDER BY BackorderYear;