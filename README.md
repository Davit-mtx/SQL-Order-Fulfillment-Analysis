# SQL Order Fulfillment Analysis (WideWorldImporters)

Analisis pemenuhan order dan profitabilitas dengan SQL Server (T-SQL) pada database contoh Microsoft, **WideWorldImporters** (data sintetis, 2013-01-01 sampai 2016-05-31).

**Pertanyaan bisnis:** di mana profit dihasilkan atau bocor, dan seberapa baik order dipenuhi?

## Temuan utama

- **Penjualan sehat.** Net revenue 172,3 juta, profit 85,7 juta, margin 49,8%. Revenue tumbuh 9,2% (2014) dan 8,1% (2015).
- **3.085 order (4,2%) tidak pernah ditagih**, senilai 5,37 juta sebelum pajak. Sebanyak 3.080 di antaranya adalah backorder.
- **Seluruh unit yang tidak terpenuhi berasal dari 9 dari 227 produk.**
- **Pemenuhan backorder memburuk.** Persentase yang ditagih dalam 90 hari turun dari 63,2% (2013) ke 38,5% (2015). Angka 2016 (40,1%) hanya dari 414 backorder.
- **Kerugian harga 320 ribu (0,37% dari profit)**, 85,6% di antaranya dari 4 varian masker zombie dengan harga list (18) di bawah biaya (19).
- **Penyebab backorder belum terbukti.** Dua dugaan diuji dan tidak didukung data: pembelian kurang dan reorder level rendah.

![Backorder: waktu pemenuhan dan kohort 90 hari](Results/05_f7_f10_backorder_deep_dive.png)

## Rekomendasi

1. Audit catatan stok 9 produk bermasalah (hitung fisik, proses penerimaan, konversi satuan).
2. Putuskan nasib 3.085 order yang menggantung: penuhi atau batalkan.
3. Pakai persentase backorder terpenuhi dalam 90 hari sebagai KPI.
4. Perbaiki harga jual 4 varian masker zombie.

## Yang dikerjakan

- 9 view di skema `reporting`
- 17 query analisis (CTE, window function, segmentasi RFM)
- Profiling data dan rekonsiliasi view terhadap tabel sumber

## Cara menjalankan

1. Unduh `WideWorldImporters-Full.bak` dari [Google Drive](https://drive.google.com/drive/folders/1529Qu-mwaTv5egbRVMkTOOoGc8Eghs3k?usp=sharing) atau [rilis resmi Microsoft](https://github.com/Microsoft/sql-server-samples/releases/tag/wide-world-importers-v1.0).
2. Restore di SQL Server.
3. Jalankan file di folder [`SQL/`](SQL/) sesuai urutan nomor, `00` sampai `07`.

Cek U1 dan R6 di file `06` memang gagal: total transaksi stok tidak cocok dengan stok tercatat. View stok bulanan yang terdampak diganti di file `07`.

Hasil setiap tahap ada di folder [`Results/`](Results/), ringkasan lengkap di [`Docs/`](Docs/).

## Keterbatasan

- Data sintetis, sehingga temuan menunjukkan metode analisis, bukan kondisi perusahaan nyata.
- Data berhenti di 2016-05-31, jadi backorder terbaru masih mungkin dipenuhi setelahnya.
- Satuan stok tidak dapat diverifikasi.
- Biaya yang dipakai untuk analisis anomali harga adalah biaya terakhir, bukan biaya saat penjualan.

## Rencana pengembangan

- **Python:** forecasting permintaan dan pemodelan.
- **Power BI:** dashboard penjualan, backorder, dan anomali harga.
