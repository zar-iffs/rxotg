import sys, os
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, 'guides'))
from guide_lib import *
from reportlab.platypus import KeepTogether

out = sys.argv[1]
TASKS_IMG = os.path.join(ROOT, 'sim', 'v20', 'guide-staff-list.png')
IMG = os.path.join(ROOT, 'guides', 'pdfimg', 'ed-000.png')
SECTIONS = [
    ('index', 'Penggunaan Harian & Editor', 'Satu portal, satu PC penghantar aktif pada satu-satu masa.'),
    ('monitor', 'Monitor, Q & pertukaran PC', 'Monitor khusus diperlukan walaupun QMS lain terbuka.'),
    ('editor', 'Editor kandungan', 'Bahagian editor bermula semula dengan langkah 1.'),
    ('tasks', 'Permintaan bantuan pesakit', 'Halaman /tasks untuk staf. Pesakit menghantar permintaan dari portal.'),
    ('trouble', 'Penyelesaian masalah harian', 'Rujuk Panduan Pemasangan & Setup untuk setup, naik taraf dan pengurusan key.'),
]

def story_fn(story, add_section):
    A = story.append; X = story.extend
    add_section('index')
    for key, label in [('monitor', 'Monitor, Q &amp; pertukaran PC'), ('editor', 'Editor kandungan'), ('tasks', 'Permintaan bantuan pesakit'), ('trouble', 'Penyelesaian masalah harian')]:
        A(P('<a href="#%s" color="#0E7C86">%s &gt;</a>' % (key, label), link))
    A(P('Mulakan operasi', h2))
    A(step(1, 'Buka shortcut Desktop RxOTG. Jika folder baru dipindah/rename, jalankan Cipta Shortcut Desktop.bat dahulu.'))
    A(step(2, 'Login pada Monitor Edge RxOTG jika diminta. Controller memulakan Monitor &gt; Bridge &gt; Uploader.'))
    A(step(3, 'Tunggu Cloud Uploader [ LIVE ], kemudian bandingkan nombor portal dengan QMS bagi kaunter aktif. LIVE memerlukan pengesahan penghantaran dan pemilik sesi ini.'))
    A(step(4, 'Boleh minimumkan Controller dan Monitor. Kekalkan kedua-duanya sepanjang operasi.'))
    X(info([
        ('QMS Monitor', 'BERSAMBUNG: data QMS diterima. MENUNGGU LOGIN: login dalam Monitor. TERPUTUS: jika telah logout atau sesi tamat, tekan Q, buka semula shortcut RxOTG dan login QMS.'),
        ('QMS Bridge', 'BERJALAN: endpoint Bridge setempat memberi respons. Semak login jika data tidak berubah.'),
        ('Cloud Uploader', 'LIVE: penghantaran dan pemilikan disahkan. BERJALAN: proses ada tetapi penghantaran belum disahkan.'),
        ('Portal', 'ONLINE: respons portal diterima. BELUM DISAHKAN: sambungan portal belum disahkan.'),
        ('Jam PC tidak tepat', 'Baharu dalam 2.0. Jika jam PC berbeza lebih kurang 25 saat daripada pelayan, Controller berhenti dan memaparkan mesej jam. Betulkan tarikh dan masa Windows, kemudian buka semula shortcut.'),
    ], w1=124))
    A(callout('Paparan pesakit ialah panduan. Terus peka dengan panggilan nombor di farmasi. Jika portal tidak sepadan dengan QMS, rujuk petugas dan selesaikan sambungan sebelum bergantung padanya. RxOTG hanya diuji dengan sistem QMS buatan GMS dalam persekitaran klinik kerajaan.'))

    add_section('monitor')
    A(callout('<b>MONITOR RxOTG - JANGAN TUTUP.</b> Boleh minimumkan. QMS di window lain tidak menggantikan monitor ini.'))
    A(P('Monitor menggunakan profil Edge khusus. Label muncul pada halaman biasa dan tajuk tab. Bagi QMS frameset, label/peringatan berada pada tajuk tab supaya struktur QMS tidak diubah. Gerakkan tetikus pada tab untuk membaca tajuk penuh.'))
    A(P('Jika monitor tertutup atau login tamat', h3))
    A(P('Jika logout, sesi tamat atau Monitor ditutup: tekan Q, tunggu Controller tamat, buka semula shortcut RxOTG dan login QMS. Login pada tab lama sahaja mungkin tidak memulihkan sambungan. Monitor tidak dibuka semula secara automatik. Jika status MENUNGGU SEMAKAN, tunggu dan semak Monitor; keadaannya belum dapat dipastikan.'))
    A(P('Berhenti atau berpindah PC', h3))
    A(step(1, 'Fokus pada Controller dan tekan <b>Q</b>. Tunggu Controller tamat. Proses berkaitan dihentikan dan pelepasan pemilik diminta.'))
    A(step(2, 'Buka RxOTG pada PC seterusnya hanya selepas PC lama berhenti. Jika crash/terputus elektrik, tunggu sehingga 60 saat selepas penghantaran sah terakhir.'))
    A(step(3, 'Jika menerima &ldquo;RxOTG sedang aktif pada PC lain&rdquo;, hentikan sistem di PC tersebut. Tekan Q pada sesi yang ditolak dan buka semula selepas itu. Tiada fungsi ambil alih.'))
    A(callout('<b>Jika Controller ditutup dengan X.</b> Dalam 2.0, Uploader berhenti sendiri dan Controller baharu membersihkan proses yang tertinggal. Namun cara yang betul tetap menekan Q, supaya pelepasan pemilik diminta dengan sempurna.'))
    A(callout('<b>Pembersihan automatik.</b> RxOTG memadam profil Monitor lama melebihi 7 hari dan log melebihi 30 hari. Fail konfigurasi dan folder operasi tidak disentuh.'))
    X(info([
        ('Sesi ini telah tamat', 'Tekan Q dan buka semula selepas pemilik lain berhenti. Sesi lama tidak boleh digunakan semula.'),
        ('Penghantaran belum disahkan', 'Semak internet, key dan login Monitor. Ini tidak semestinya bermaksud PC lain aktif.'),
        ('Versi tidak sepadan', 'Hentikan melalui Q. Mesej Kod Worker terlalu lama atau Pakej RxOTG terlalu lama bermakna versi Worker dan folder operasi tidak serasi. Semak bersama pentadbir setup.'),
    ], w1=124))
    A(P('127.0.0.1:8080 ialah alamat setempat setiap PC. Sekatan penghantaran mengikut portal/database, bukan kerana dua PC menggunakan localhost atau IP QMS yang sama.', note))

    add_section('editor')
    steps = [
        'Tambah /editor pada URL portal dalam pelayar. Salin key aktif melalui Kod &amp; Key Portal RxOTG dan klik Sambung portal.',
        'Klik tajuk kad untuk buka/tutup. Gunakan + Carousel dan + Bahagian pautan (di tajuk CAROUSEL dan PAUTAN) serta + Pautan mengikut kandungan yang diperlukan.',
        'Ubah tajuk, pautan HTTPS dan pilihan ikon. Untuk carousel, tampal URL video YouTube untuk thumbnail automatik. Gambar penuh dengan latar kabur dipaparkan tanpa regangan. Untuk gambar sendiri, upload dan laras fokus/zoom. Pratonton belum diterbitkan sehingga disimpan.',
        'Klik Simpan ke portal, kemudian refresh portal pesakit. Perubahan kandungan tidak memerlukan redeploy Worker.',
    ]
    for i, t in enumerate(steps, 1): A(step(i, t))
    iw = 250; ih = iw * 1366 / 1100
    cap_rows = [P('<b>Kawalan kad collapsed</b>', cell), P('Checkbox: papar/sembunyikan.', cell), P('Tong sampah: padam.', cell),
                P('Pemegang tiga garis: seret untuk susun; kekunci atas/bawah juga boleh digunakan apabila pemegang difokuskan.', cell),
                P('Maklum balas kekal terakhir; ruang susunannya tidak aktif. Bahagian ini sentiasa ada, dengan pautan borang asal. Tukar URL https://, atau nyahtanda kotak dan simpan untuk membuangnya daripada portal pesakit.', cell)]
    t = Table([[Image(IMG, width=iw, height=ih), cap_rows]], colWidths=[iw + 14, CW - iw - 14])
    t.setStyle(TableStyle([('VALIGN', (0, 0), (-1, -1), 'TOP'), ('LEFTPADDING', (0, 0), (-1, -1), 0)]))
    t.hAlign = 'LEFT'; A(t)
    A(P('Tangkapan skrin pelayar ujian; kandungan contoh, bukan portal klinik live.', cap))

    A(callout('<b>Bantuan farmasi.</b> Tajuk paling atas dalam editor, seperti di portal; kad Butang "Minta bantuan" dengan suis di kanan. Aktif secara lalai: pesakit nampak butang <b>Minta bantuan</b>. Matikan suis (Tidak aktif) dan simpan untuk menyembunyikan butang itu dan menolak permintaan baharu. Pratonton menunjukkan kad ini di atas (malap jika dimatikan). Permintaan yang sudah diterima kekal di halaman /tasks. Bahagian yang sama mengurus <b>senarai pilihan dan sub-pilihan</b> khusus farmasi anda (cth. Kaunseling peranti ubat: Pen insulin, Inhaler): tambah, namakan semula, seret untuk menyusun, aktifkan untuk paparkan, padam, atau Pulihkan senarai asal. Had 12 pilihan, 12 sub-pilihan setiap satu, 80 aksara, sekurang-kurangnya satu pilihan aktif. <b>PIN staf</b> untuk /tasks ditetapkan di bawah senarai ini (terus berkuat kuasa, tanpa Simpan). Permintaan lama kekal dengan perkataan asal.'))

    add_section('tasks')
    A(P('Pesakit boleh menekan <b>Minta bantuan</b> di portal untuk memilih satu pilihan daripada senarai farmasi anda, dan sub-pilihan jika ada. Mereka mengisi nombor tiket (wajib, mesti ada dalam giliran hari ini), nama dan nota (pilihan), dan mesti bersetuju dengan notis privasi. Satu tiket hanya boleh ada satu permintaan terbuka. Jika sistem giliran tidak dikemas kini, pesakit diminta ke kaunter. <b>Nombor telefon tidak dikumpul</b> (PDPA): jika perlu, staf bertanya sendiri semasa melayan pesakit. Pesakit menerima kod rujukan berdasarkan tarikh, contoh <b>261201-01</b> (permintaan pertama 1 Disember 2026).'))
    A(P('Buka halaman staf', h3))
    A(step(1, 'Pada pelayar, buka alamat portal diikuti <b>/tasks</b>, contohnya https://nama-klinik.workers.dev/tasks. Letakkan sebagai penanda halaman pada PC farmasi.'))
    A(step(2, 'Masukkan <b>PIN staf</b> (6 digit, ditetapkan di Editor; dikunci selepas 20 cubaan salah sehingga PIN baharu ditetapkan) atau key editor. Tanda <b>Ingat peranti</b> (8 jam) hanya pada peranti peribadi, bukan PC kongsi. Untuk melog keluar semua peranti staf tanpa menukar PIN, tekan <b>Log keluar semua peranti</b> di Editor (bahagian Bantuan farmasi). Isi <b>Nama staf</b> (ikon orang) supaya rakan tahu siapa yang mengambil tugas.'))
    A(step(3, 'Tekan ikon <b>pembesar suara</b> (Aktifkan bunyi) sekali selepas membuka halaman; ikon <b>kunci</b> mengunci halaman. Bunyi berulang setiap 45 saat selagi ada permintaan Baharu. Halaman menyemak setiap 5 saat; tajuk tab berkelip jika tab di latar.'))
    A(step(4, 'Tekan <b>Ambil</b> untuk mengambil tugas, <b>Selesai</b> apabila siap, <b>Lepaskan</b> jika orang lain akan mengambilnya, atau <b>Buka semula</b> jika perlu diteruskan. Selepas Ambil, boleh isi <b>Catatan ringkas</b> sebelum Selesai.'))
    A(P('Memanggil pesakit', h3))
    A(P('Nombor tiket dipaparkan besar pada setiap kad. <b>Panggil nombor itu di QMS seperti biasa.</b> RxOTG hanya membaca QMS dan tidak boleh memanggil dari halaman ini. Garis status kad menunjukkan sama ada tiket sedang dipanggil, sudah dilayan atau belum dipanggil, dan menjadi &ldquo;tidak tersedia&rdquo; jika data QMS sudah lama.'))
    iw = 160; ih = iw * 720 / 1000
    I = Image(TASKS_IMG, width=iw, height=ih); I.hAlign='LEFT'; A(I); A(P('Tangkapan skrin pelayar ujian dengan data contoh, bukan klinik live.', cap))
    X(info([
        ('Simpanan data', 'Selesai dipadam selepas 24 jam, semua selepas 7 hari. IP tidak disimpan. Halaman memaparkan nama dan nota pesakit: jangan kongsi key, tutup tab apabila meninggalkan PC. Log mingguan (tanpa nama atau nota) disimpan sendiri dalam Logs\\Tasks selepas Cipta pintasan desktop.'),
        ('Had penyalahgunaan', '3 permintaan setiap 10 minit seorang, 40 sehari satu klinik; selepas itu pesakit diminta ke kaunter.'),
    ], w1=124))

    add_section('trouble')
    X(info([
        ('Portal nombor tidak berubah', 'Semak Controller dan nombor QMS. Jika sambungan terputus selepas logout atau sesi tamat: tekan Q, tunggu Controller tamat, buka semula shortcut RxOTG dan login QMS. Tunggu LIVE dan bandingkan nombor semula.'),
        ('Jam PC berbeza', 'Controller berhenti dengan mesej jam. Betulkan tarikh, masa dan zon waktu Windows (selaraskan dengan pelayan masa), kemudian buka semula shortcut.'),
        ('Data Bridge sudah lama', 'Bridge tidak menerima data baharu daripada QMS walaupun jam PC betul. Semak login Monitor dan sambungan QMS; jika perlu tekan Q dan buka semula.'),
        ('Nombor tiket di halaman pesakit', 'Menerima 4 hingga 6 digit; siri lain (cth. 3001) tidak pernah dipersoalkan. Huruf atau simbol (30A1) ditolak: &ldquo;hanya mengandungi angka&rdquo;. Selepas 30 nombor dipelajari, panjang berbeza (6 digit jika farmasi guna 4) mendapat petunjuk lembut dengan Teruskan juga; tidak pernah menyekat.'),
        ('Nombor lama kembali di kad kaunter', 'QMS kadangkala memaparkan semula nombor yang sudah dipanggil (kira-kira 2 minit kemudian) tanpa panggilan baharu. Mulai 2.0 b9, paparan semula dalam masa 140 saat selepas panggilan nombor itu diabaikan pada kad kaunter dan senarai Nombor panggilan terkini, jadi nombor lama itu tidak menggantikan nombor yang lebih baharu. Panggilan semula selepas itu (termasuk melalui fungsi random QMS) tetap dipaparkan.'),
        ('Key atau PIN ditolak', 'Gunakan key daripada konfigurasi operasi, atau PIN dari Editor. Lima PIN salah mengunci peranti 15 minit (key masih boleh). Menukar PIN melog keluar semua peranti.'),
        ('Tiada bunyi atau permintaan baharu', 'Tekan ikon pembesar suara semula selepas memuat semula /tasks. Semak key dan bahawa Bantuan farmasi masih ditandakan dalam editor.'),
        ('Kandungan diubah sesi lain', 'Putus dan sambung semula editor untuk muat versi terkini, kemudian ulang perubahan. Elakkan dua staf menyimpan serentak.'),
        ('Gambar tidak sesuai', 'Upload imej yang jelas, laras fokus dan zoom. Thumbnail YouTube memerlukan pautan video, bukan saluran atau playlist; jika gagal, upload gambar sendiri.'),
        ('Shortcut tidak berfungsi', 'Buka folder operasi sebenar dan jalankan Cipta Shortcut Desktop semula. Start-RxOTG-Controller.bat boleh digunakan sebagai alternatif.'),
        ('Gagal selepas tukar key', 'Tekan Q. Pastikan key config dan UPDATE_KEY Cloudflare sepadan, kemudian buka semula RxOTG. Uploader yang sedang berjalan tidak membaca key baharu.'),
        ('Perlu log untuk bantuan', 'Tekan Q dan tunggu Controller tamat. Beri mesej ralat kepada pentadbir; jangan kongsi key.'),
    ], w1=124))
    A(callout('Jika hanya satu PC digunakan, abaikan bahagian PC tambahan dalam panduan setup. Untuk klinik baharu, gunakan Setup dengan portal/database sendiri.'))

build(out, 'Penggunaan Harian & Editor', 'Panduan Penggunaan Harian & Editor', 'RxOTG 2.0 / Panduan pengguna', SECTIONS, 'RxOTG - Panduan Penggunaan Harian & Editor', story_fn)
print('built', out)
