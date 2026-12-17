# Bukti running SQL: WideWorldImporters

Screenshot hasil running (SSMS) untuk skrip di folder `wwi/`. Satu gambar per skrip atau kelompok query, tanpa duplikat. Nama server dan user di status bar disamarkan.

| Gambar | Skrip | Isi |
| --- | --- | --- |
| 00_row_counts_and_date_range.png | 00_profiling | Jumlah baris per tabel dan rentang order (2013-01-01 sampai 2016-05-31) |
| 00_profiling_checks.png | 00_profiling | Pemeriksaan kualitas data (order tanpa invoice, ExtendedPrice, credit note, baris janggal) |
| 01_reporting_views_created.png | 01_reporting_views | Pembuatan skema dan view `reporting` berhasil |
| 02_q1_q5_sales_summary.png | 02_analysis_queries | Q1 sampai Q5: ringkasan tahunan, kategori, territory, top pelanggan, tren bulanan |
| 02_q7_q9_margin_and_pareto.png | 02_analysis_queries | Q7 sampai Q9: margin produk, Pareto pelanggan, pelanggan margin rendah |
| 02_q12_q17_operations.png | 02_analysis_queries | Q12 sampai Q17: pengiriman, fill rate, piutang, stok, supplier |
| 03_f1_f3_anomalies.png | 03_followup_investigations | Order tanpa invoice, sebaran keterlambatan, baris rugi |
| 04_f4_f6_root_cause.png | 04_root_cause | Keterlambatan menurut jenis order, produk di balik order tak tertagih, tren backorder |
| 05_f7_f10_backorder_deep_dive.png | 05_backorder_deep_dive | Waktu pemenuhan, kohort 90 hari, status stok, profit per desil |
| 06_views_and_reconciliation.png | 06_dashboard_views_and_checks | Verifikasi satuan stok, rekonsiliasi R1 sampai R6, segmen pelanggan |
| 07_supply_diagnostics.png | 07_supply_diagnostics_and_final_views | Diagnosis pasokan, fill rate per tahun, rekonsiliasi R7 dan R8 |

Tidak disertakan: screenshot error Msg 130 (sudah diperbaiki di skrip 03), lanjutan daftar tabel, dan tangkapan yang tumpang tindih dengan gambar di atas.
