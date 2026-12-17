/* =====================================================================
   00_profiling.sql
   Data profiling WideWorldImporters sebelum analisis.
   Jalankan blok per blok (P1, P2, ...) dan catat hasilnya di README.
   ===================================================================== */
USE WideWorldImporters;
GO

-- P1. Order vs invoice: berapa order yang tidak punya invoice?
SELECT
    (SELECT COUNT(*) FROM Sales.Orders) AS TotalOrders,
    (SELECT COUNT(DISTINCT OrderID) FROM Sales.Invoices WHERE OrderID IS NOT NULL) AS OrdersWithInvoice,
    (SELECT COUNT(*) FROM Sales.Orders o
      WHERE NOT EXISTS (SELECT 1 FROM Sales.Invoices i WHERE i.OrderID = o.OrderID)) AS OrdersWithoutInvoice;

-- P1b. Order tanpa invoice per tahun (apakah menumpuk di akhir periode?)
SELECT YEAR(o.OrderDate) AS OrderYear, COUNT(*) AS OrdersWithoutInvoice
FROM Sales.Orders o
WHERE NOT EXISTS (SELECT 1 FROM Sales.Invoices i WHERE i.OrderID = o.OrderID)
GROUP BY YEAR(o.OrderDate)
ORDER BY OrderYear;

-- P2. Apakah satu order bisa punya lebih dari satu invoice? (menentukan grain saat JOIN)
SELECT OrderID, COUNT(*) AS InvoiceCount
FROM Sales.Invoices
GROUP BY OrderID
HAVING COUNT(*) > 1
ORDER BY InvoiceCount DESC;

-- P3. Apakah ExtendedPrice sudah termasuk pajak? (menentukan definisi revenue)
SELECT
    COUNT(*) AS TotalLines,
    SUM(CASE WHEN ABS(ExtendedPrice - (Quantity * UnitPrice + TaxAmount)) < 0.01 THEN 1 ELSE 0 END) AS ExtendedEqualsQtyPricePlusTax,
    SUM(CASE WHEN ABS(ExtendedPrice - (Quantity * UnitPrice)) < 0.01 THEN 1 ELSE 0 END) AS ExtendedEqualsQtyPrice
FROM Sales.InvoiceLines;

-- P4. Credit note: berapa banyak, dan apakah nilainya negatif?
SELECT i.IsCreditNote,
       COUNT(DISTINCT i.InvoiceID) AS Invoices,
       COUNT(*)                    AS InvoiceLines,
       SUM(il.Quantity)            AS TotalQty,
       SUM(il.LineProfit)          AS TotalProfit
FROM Sales.Invoices i
JOIN Sales.InvoiceLines il ON il.InvoiceID = i.InvoiceID
GROUP BY i.IsCreditNote;

-- P5. Berapa invoice yang tidak punya konfirmasi waktu pengiriman?
SELECT COUNT(*) AS TotalInvoices,
       SUM(CASE WHEN ConfirmedDeliveryTime IS NULL THEN 1 ELSE 0 END) AS NoConfirmedDelivery
FROM Sales.Invoices;

-- P6. Sebaran selisih hari: pengiriman aktual vs ExpectedDeliveryDate
SELECT DATEDIFF(DAY, o.ExpectedDeliveryDate, CAST(i.ConfirmedDeliveryTime AS date)) AS DaysVsExpected,
       COUNT(*) AS Invoices
FROM Sales.Invoices i
JOIN Sales.Orders o ON o.OrderID = i.OrderID
WHERE i.ConfirmedDeliveryTime IS NOT NULL
GROUP BY DATEDIFF(DAY, o.ExpectedDeliveryDate, CAST(i.ConfirmedDeliveryTime AS date))
ORDER BY DaysVsExpected;

-- P7. Kelengkapan data per bulan (cari bulan kosong atau anomali)
SELECT YEAR(OrderDate) AS Yr, MONTH(OrderDate) AS Mo, COUNT(*) AS Orders
FROM Sales.Orders
GROUP BY YEAR(OrderDate), MONTH(OrderDate)
ORDER BY Yr, Mo;

-- P8. Baris janggal di invoice line
SELECT
    SUM(CASE WHEN LineProfit < 0 THEN 1 ELSE 0 END) AS NegativeProfitLines,
    SUM(CASE WHEN Quantity = 0 THEN 1 ELSE 0 END)   AS ZeroQtyLines,
    SUM(CASE WHEN UnitPrice IS NULL THEN 1 ELSE 0 END) AS NullPriceLines
FROM Sales.InvoiceLines;

-- P9. Hubungan produk-grup stok adalah many-to-many (risiko menggandakan angka)
SELECT COUNT(*) AS BridgeRows,
       COUNT(DISTINCT StockItemID) AS DistinctItems
FROM Warehouse.StockItemStockGroups;