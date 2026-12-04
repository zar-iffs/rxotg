import sys, os
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, 'guides'))
from guide_lib import *
from reportlab.graphics.shapes import Drawing, Rect, String, Line, Circle
from reportlab.graphics import renderPDF
from reportlab.platypus import KeepTogether

out = sys.argv[1]
SECTIONS = [
    ('index', 'Panduan Pemasangan & Setup', 'Satu Setup untuk semua klinik. Klik tajuk untuk terus ke bahagiannya.'),
    ('setup', 'Setup biasa', 'Setup ada 4 langkah. Bar di atas tetingkap menunjukkan langkah semasa.'),
    ('upgrade', 'Untuk pengguna RxOTG sedia ada', 'Bahagian pilihan. Gunakan Setup yang sama.'),
    ('keyportal', 'Kod & Key Portal RxOTG', 'Buka melalui Langkah 2 dalam Setup. Salinan utiliti disimpan dalam folder Cloudflare.'),
    ('qr', 'QR tiket & tiga poster', 'Output hanya dijana selepas URL dan key portal disahkan.'),
    ('extra', 'Pilihan: PC tambahan', 'Abaikan bahagian ini jika RxOTG digunakan pada satu PC sahaja.'),
    ('trouble', 'Penyelesaian masalah setup', 'Betulkan sebab ralat, kemudian cuba semula.'),
]


def layout_figure():
    """Schematic of the Setup window. Drawn from the layout, not a screenshot."""
    w, h = CW, 290
    d = Drawing(w, h)
    d.add(Rect(0, 0, w, h, rx=8, ry=8, fillColor=colors.white, strokeColor=LINE, strokeWidth=1))
    d.add(Rect(0, h - 26, w, 26, fillColor=NAVY, strokeColor=NAVY))
    d.add(String(12, h - 17, 'RxOTG 2.0 - Persediaan', fontName='DV-B', fontSize=8.5, fillColor=colors.white))
    names = ['Maklumat farmasi', 'Portal Cloudflare', 'Semak portal', 'Siap']
    for i, n in enumerate(names):
        x = 12 + i * (w - 24) / 4
        d.add(Circle(x + 9, h - 46, 7, fillColor=TEAL if i == 0 else colors.white, strokeColor=TEAL if i == 0 else GREY, strokeWidth=1))
        d.add(String(x + 9, h - 49, str(i + 1), fontName='DV-B', fontSize=7, fillColor=colors.white if i == 0 else GREY, textAnchor='middle'))
        d.add(String(x + 21, h - 49, n, fontName='DV-B' if i == 0 else 'DV', fontSize=7.4, fillColor=TEAL if i == 0 else GREY))
    d.add(Line(0, h - 62, w, h - 62, strokeColor=LINE))
    def field(x, y, lab, val, hint, ww):
        d.add(String(x, y, lab, fontName='DV-B', fontSize=7.2, fillColor=INK))
        d.add(Rect(x, y - 23, ww, 16, rx=3, ry=3, fillColor=colors.white, strokeColor=GREY, strokeWidth=0.7))
        d.add(String(x + 6, y - 18, val, fontName='DV', fontSize=7.2, fillColor=INK))
        d.add(String(x, y - 33, hint, fontName='DV', fontSize=6.6, fillColor=colors.HexColor('#16783C')))
    y = h - 86
    field(14, y, 'Nama farmasi', 'Farmasi KK Contoh', '✓ Seperti pada papan tanda klinik.', w - 28); y -= 56
    half = (w - 28 - 16) / 2
    field(14, y, 'Kod ringkas klinik', 'KKC', '✓ Huruf atau nombor, contoh KKS.', half)
    field(14 + half + 16, y, 'Alamat QMS', '10.138.2.77', '✓ IP atau nama hos, tanpa http://', half); y -= 44
    d.add(Line(14, y, w - 14, y, strokeColor=LINE)); y -= 18
    d.add(String(14, y, 'Folder untuk fail RxOTG', fontName='DV-B', fontSize=7.2, fillColor=INK))
    d.add(Rect(14, y - 23, w - 28 - 68, 16, rx=3, ry=3, fillColor=colors.white, strokeColor=GREY, strokeWidth=0.7))
    d.add(String(20, y - 18, 'C:\\Users\\Pengguna\\Desktop', fontName='DV', fontSize=7.2, fillColor=INK))
    d.add(Rect(w - 14 - 60, y - 23, 60, 16, rx=3, ry=3, fillColor=colors.white, strokeColor=GREY, strokeWidth=0.7))
    d.add(String(w - 14 - 30, y - 18, 'Pilih...', fontName='DV', fontSize=7.2, fillColor=INK, textAnchor='middle'))
    d.add(String(14, y - 33, '✓ Folder boleh digunakan. Jangan muat naik ke Google Drive atau OneDrive.', fontName='DV', fontSize=6.6, fillColor=GREY))
    d.add(Rect(w - 108, 8, 96, 20, rx=4, ry=4, fillColor=TEAL, strokeColor=TEAL))
    d.add(String(w - 60, 14.5, 'Seterusnya', fontName='DV-B', fontSize=7.8, fillColor=colors.white, textAnchor='middle'))
    d.add(Rect(w - 214, 8, 96, 20, rx=4, ry=4, fillColor=colors.white, strokeColor=GREY))
    d.add(String(w - 166, 14.5, 'Kembali', fontName='DV', fontSize=7.8, fillColor=INK, textAnchor='middle'))
    return d


class Fig(Flowable):
    def __init__(self, d): super().__init__(); self.d = d; self.width = d.width; self.height = d.height
    def wrap(self, aw, ah): return (self.d.width, self.d.height)
    def draw(self): renderPDF.draw(self.d, self.canv, 0, 0)


def story_fn(story, add_section):
    A = story.append; X = story.extend
    # ---- index ----
    add_section('index')
    for key, label in [('setup', 'Setup biasa'), ('upgrade', 'Untuk pengguna RxOTG sedia ada'), ('keyportal', 'Kod &amp; Key Portal RxOTG'),
                       ('qr', 'QR tiket &amp; tiga poster'), ('extra', 'Pilihan: PC tambahan'), ('trouble', 'Penyelesaian masalah')]:
        A(P('<a href="#%s" color="#0E7C86">%s &gt;</a>' % (key, label), link))
    A(P('Sebelum bermula', h2))
    A(P('Gunakan PC Windows 10/11 dengan Windows PowerShell 5.1, Microsoft Edge dan Windows Script Host (cscript). PC perlu mencapai QMS dalaman serta internet HTTPS. <b>RxOTG hanya diuji dengan sistem QMS buatan GMS dalam persekitaran klinik kerajaan.</b> '
        'Pastikan tarikh dan masa PC betul. Jika jam PC berbeza lebih 25 saat daripada pelayan, RxOTG tidak akan bermula dan memberi arahan untuk membetulkannya.'))
    A(P('Extract All ZIP penuh dahulu. Buka 01 - START SETUP.bat dari folder yang diekstrak. Jangan jalankan terus dari ZIP. Gunakan akaun Cloudflare farmasi yang diberi akses: '
        '<a href="https://dash.cloudflare.com/" color="#0E7C86">buka dashboard Cloudflare</a>.'))
    A(callout('Sudah menggunakan RxOTG? Baca bahagian pilihan Untuk pengguna RxOTG sedia ada sebelum mengemas kini Cloudflare. Setup menghasilkan folder baharu; pemasangan lama tidak digantikan.'))
    A(callout('<b>Baharu dalam RxOTG 2.0.</b> Setup kini 4 langkah dengan bar kemajuan dan ralat di bawah setiap ruangan. Siri nombor tiket automatik: tiada ruangan untuknya, dan halaman pesakit menerima nombor tiket 4 hingga 6 digit mengikut penomboran QMS klinik. Portal mempelajari panjang nombor yang pernah dipanggil dan hanya memberi petunjuk lembut jika pesakit menaip nombor berpanjang berbeza (cth. 6 digit jika klinik guna 4 digit); siri lain dengan panjang sama tidak pernah dipersoalkan dan petunjuk tidak pernah menyekat. '
              'Bahagian maklum balas sentiasa ada pada portal dengan pautan asal; ubah atau buangnya kemudian melalui Editor. Ada juga ujian folder output, amaran folder yang disegerak ke awan dan ringkasan persediaan untuk dicetak. '
              'Jika jam PC tidak tepat atau tetingkap Controller ditutup dengan X, RxOTG memberi mesej yang jelas dan membersihkan sendiri proses yang tertinggal. Portal kini juga mempunyai butang Minta bantuan untuk pesakit, dengan halaman staf di /tasks; pilihan bantuan dan sub-pilihannya diubah suai oleh farmasi melalui Editor. Tiada langkah Setup tambahan; lihat Panduan Harian &amp; Editor.'))
    A(P('Sebelum digunakan untuk pesakit, semak operasi pada PC klinik: sambungan Edge/QMS, ikon shortcut dan imbasan QR selepas cetakan.'))

    # ---- setup biasa ----
    add_section('setup')
    A(P('Langkah 1 - Maklumat farmasi', h3))
    A(P('Buka 01 - START SETUP.bat. Isi empat ruangan berikut. Jika ada tanda ✕ di bawah sesuatu ruangan, betulkan sebelum klik Seterusnya. Tanda ✓ bermaksud ruangan sah.'))
    X(info([
        ('Nama farmasi', 'Seperti pada papan tanda klinik, maksimum 80 aksara. Tanda petik yang disalin daripada Word ditukar kepada tanda biasa.'),
        ('Kod ringkas klinik', '2 hingga 20 huruf, nombor atau sempang, tanpa ruang. Digunakan untuk nama folder, contoh KKS.'),
        ('Alamat QMS', 'IP atau nama hos sahaja, tanpa http:// dan tanpa /. Contoh: 10.138.2.77.'),
        ('Folder untuk fail RxOTG', 'Desktop secara lalai. Klik Pilih... untuk menukar. Setup menguji bahawa folder boleh ditulis sebelum menjana apa-apa.'),
    ], w1=124))
    A(callout('<b>Folder RxOTG mengandungi UPDATE_KEY.</b> Jangan muat naik atau salin folder ini ke Google Drive atau OneDrive. Jika Setup memaparkan amaran bahawa folder disegerak ke awan, '
              'pilih folder lain melalui Pilih.... Jika Setup memaklumkan folder tidak boleh ditulis (biasa pada PC yang dikeraskan oleh pembekal), pilih folder lain yang dibenarkan.', 'warn'))
    A(KeepTogether([Fig(layout_figure()), Spacer(1, 4), P('Gambar rajah susun atur Setup, bukan tangkapan skrin. Rupa sebenar tetingkap mungkin sedikit berbeza.', cap)]))
    A(step(1, 'Klik <b>Seterusnya</b>. Setup menjana kod Worker dan key portal, kemudian mengunci ruangan Langkah 1. Jika tersilap, klik <b>Mula semula</b> di bahagian bawah tetingkap. Kod dan key baharu dijana dan anda mesti menyalinnya semula ke Cloudflare.'))
    A(P('Langkah 2 - Portal Cloudflare', h3))
    A(step(2, 'Klik <b>Buka Kod &amp; Key Portal RxOTG</b> dan biarkan tetingkap itu terbuka semasa menyediakan Cloudflare supaya kod dan key mudah disalin. Tanda kotak 1 apabila siap.'))
    A(step(3, 'Di Cloudflare, buka Workers &amp; Pages dan cipta Worker. Klik Salin kod dalam utiliti, gantikan keseluruhan kod Worker dengan salinan itu dan Deploy. '
              'Cipta satu database D1 untuk klinik ini; pada Worker &gt; Bindings tambah D1 dengan nama binding tepat DB. '
              'Pada Worker &gt; Settings &gt; Variables and Secrets, tambah Secret bernama tepat UPDATE_KEY, klik Salin key dalam utiliti, paste nilainya dan deploy. Tanda kotak 2.'))
    A(step(4, 'Salin alamat Worker yang berakhir .workers.dev (tanpa /editor), tanda kotak 3 dan tampal alamat ke ruangan <b>Alamat portal RxOTG</b>. '
              'Butang Seterusnya hanya aktif apabila ketiga-tiga kotak ditanda dan alamat bermula https://. Baris di bawah butang menerangkan apa yang masih diperlukan.'))
    A(P('Langkah 3 - Semak portal', h3))
    A(step(5, 'Setup menyemak portal secara automatik. Jika lulus (✓ Portal disahkan), klik <b>Seterusnya</b>. Jika gagal (✕), baca mesej, betulkan di Cloudflare, kemudian klik <b>Semak semula</b>. '
              'Key ditolak bermaksud UPDATE_KEY di Cloudflare tidak sepadan. Portal tidak dapat dihubungi bermaksud masalah alamat atau internet.'))
    A(P('Langkah 4 - Siap', h3))
    A(step(6, 'Semak ringkasan, kemudian klik <b>Jana folder RxOTG</b> dan tunggu sehingga skrin Siap dipaparkan. Folder hasil dinamakan RxOTG-KODKLINIK.'))
    A(step(7, 'Klik <b>Buka folder RxOTG</b> dan letakkan subfolder RxOTG di lokasi akhir, bukan dalam folder yang disegerak ke Drive. Kemudian klik <b>Cipta pintasan desktop</b> (ia juga memasang log tugasan mingguan) dan buka shortcut untuk login Monitor QMS. '
              'Jika folder dipindah selepas itu, jalankan Cipta Shortcut Desktop.bat semula. <b>Buka ringkasan</b> memaparkan fail untuk dicetak; ia tidak mengandungi key.'))
    A(callout('Jika folder RxOTG-KODKLINIK sudah wujud, Setup menggunakan nama seperti RxOTG-KODKLINIK (2) supaya folder lama tidak ditimpa. Nama tab/menu Cloudflare boleh berubah. '
              'Yang mesti tepat ialah kod Worker, database klinik, binding DB, secret UPDATE_KEY dan URL portal. Tiada deployment dibuat secara automatik oleh setup.'))

    # ---- upgrade ----
    add_section('upgrade')
    A(P('Selepas operasi, tekan Q. Simpan folder operasi serta kod Worker klinik yang sedang berfungsi. Catat URL Worker dan database yang terikat sebagai DB. Jangan padam atau reset D1.'))
    A(step(1, 'Buka START SETUP. Isi maklumat klinik dan IP QMS yang sama seperti pemasangan lama.  Pilih folder output berasingan, kemudian klik <b>Seterusnya</b>.'))
    A(step(2, 'Di Langkah 2, klik Buka Kod &amp; Key Portal RxOTG.'))
    A(step(3, 'Tick Kekalkan UPDATE_KEY sedia ada, kemudian klik Pilih konfigurasi lama.'))
    A(step(4, 'Buka folder RxOTG yang sedang digunakan pada PC lama. Pilih fail RxOTG-Uploader.config.json dalam folder itu. Tidak perlu menaip atau menampal key.'))
    A(step(5, 'Pastikan mesej UPDATE_KEY sedia ada berjaya dikekalkan dipaparkan. Jika fail tidak sah, pilih fail lain; key sebelumnya tidak ditukar.'))
    A(step(6, 'Teruskan aliran biasa: deploy kod Worker 2.0 ke Worker asal, kekalkan URL, binding DB serta D1 asal. Biarkan secret UPDATE_KEY sedia ada.'))
    A(step(7, 'Masukkan URL portal asal dalam Setup. Langkah 3 menyemak portal, kemudian klik <b>Jana folder RxOTG</b> pada Langkah 4. Jalankan folder baharu hanya selepas skrin Siap dipaparkan.'))
    A(callout('Mengekalkan key bukan keseluruhan naik taraf. Kod Worker masih perlu dikemas kini. URL, binding DB, database dan kandungan editor mesti dikekalkan. Jangan cipta database pengganti. '
              'Setup 2.0 menolak portal yang masih menggunakan kod Worker lama, jadi deploy kod Worker 2.0 dahulu. Nombor binaan kini 2.0 pada Worker dan folder operasi: folder operasi lama berhenti dengan mesej Deploy kod Worker v2.0 sebaik Worker 2.0 dipasang, jadi jana dan jalankan folder 2.0 pada waktu yang sama.'))
    A(P('Jika menggunakan key lama, Bridge lama turut disalin tanpa perubahan apabila failnya tersedia dan IP QMS sepadan. Simpan folder lama sehingga ujian klinik selesai. Jika Bridge lama tiada, hentikan dan dapatkan folder operasi lengkap.'))
    A(callout('<b>Untuk kembali ke versi lama:</b> tekan Q, deploy semula kod Worker lama klinik itu, dan jalankan folder operasi lama dengan UPDATE_KEY yang sama. Tukar ketiga-tiganya bersama.'))

    # ---- key portal ----
    add_section('keyportal')
    A(P('Untuk klinik baharu, key 24 aksara dijana automatik oleh Setup. Utiliti dan Setup menggunakan key yang sama. Tidak perlu mencipta atau menaip key sendiri. Key memberi kebenaran kepada Uploader dan editor.'))
    X(info([
        ('Kod Worker', 'Kotak kod padat boleh discroll. Salin kod menyalin keseluruhan sumber, termasuk bahagian di luar paparan. Notifikasi ringkas mengesahkan salinan.'),
        ('UPDATE_KEY', 'Key disembunyikan secara asal. Papar / Sembunyi mengawal paparan; Salin key menyalin nilai tepat. Jangan kongsi key atau screenshot yang mendedahkannya.'),
        ('Kekalkan key lama', 'Tick Kekalkan UPDATE_KEY sedia ada untuk memaparkan Pilih konfigurasi lama. Pilih konfigurasi Uploader lama melalui dialog fail Windows.'),
        ('Fail tidak sah', 'Jika fail tiada, rosak atau tiada key yang boleh digunakan, pilih fail lain. Konfigurasi lama dan key terakhir kekal.'),
        ('Selepas Siap', 'Utiliti membaca key konfigurasi siap. Pilihan import tidak lagi mengubah pemasangan aktif. Untuk persediaan lain, jana folder baharu.'),
    ], w1=130))
    A(P('Semakan dalam Setup', h3))
    A(P('Selepas melengkapkan Cloudflare, Langkah 3 dalam Setup menyemak portal secara automatik. Key diterima bermaksud API mengesahkan kebenaran. Key ditolak berbeza daripada portal tidak dapat dihubungi. '
        'Jika DB atau versi belum betul, betulkan di Cloudflare dan klik Semak semula.'))
    A(callout('Utiliti tidak mengubah Cloudflare, tidak membaca secret Cloudflare dan tidak menyediakan wizard penyelarasan online. Jika key lama tidak tersedia, dapatkan konfigurasi yang betul daripada pentadbir; jangan meneka key.'))

    # ---- QR ----
    add_section('qr')
    X(info([
        ('100 × 100 px', 'RxOTG-Tiket-100px.bmp - pilihan kecil. Mulakan ujian pada ruang tiket yang tersedia.'),
        ('140 × 140 px', 'RxOTG-Tiket-140px.bmp - pilihan pertengahan.'),
        ('180 × 180 px', 'RxOTG-Tiket-180px.bmp - pilih jika ruang tiket mencukupi.'),
        ('1800 × 1800 px', 'RxOTG-Poster-A4-1800px.png - QR resolusi tinggi untuk kegunaan poster.'),
        ('Tiga poster A4', 'Poster-Klinik-A4; Poster-02-Portrait-A4; Poster-03-Landscape-A4. Setiap reka bentuk mempunyai PNG dan PDF dalam Kod QR.'),
    ], w1=130))
    A(step(1, 'Dalam tetapan templat tiket QMS, gantikan imej QR dengan BMP pilihan. Cara/menu tepat bergantung pada QMS klinik; simpan salinan templat asal.'))
    A(step(2, 'Kekalkan bentuk segi empat sama dan ruang putih sekeliling QR. Elakkan crop, stretch atau meletakkan teks di atas QR.'))
    A(step(3, 'Cetak satu tiket dan satu poster pada saiz sebenar. Imbas dengan telefon dan pastikan URL serta nama klinik betul sebelum menggandakan cetakan.'))
    A(callout('Decode digital tidak sama dengan scan cetakan. Ujian fail digital mengesahkan kandungan imej. Kualiti pencetak, skala, dakwat dan kertas hanya boleh disahkan melalui cetakan fizikal.'))

    # ---- extra PC ----
    add_section('extra')
    A(callout('Bahagian pilihan - penggunaan pada PC tambahan. Ikuti hanya jika mahu menyediakan RxOTG pada PC tambahan. Jalankan satu PC sahaja pada satu-satu masa bagi portal yang sama.'))
    A(callout('<b>Amaran:</b> folder operasi mengandungi UPDATE_KEY dalam RxOTG-Uploader.config.json. Jika menggunakan Google Drive, pastikan akaun itu terhad kepada pentadbir dan padam salinan di Drive '
              'selepas dimuat turun di PC destinasi. Pemacu USB ialah pilihan yang lebih selamat.', 'warn'))
    A(P('Pada PC sumber', h3))
    A(step(1, 'Sebaiknya selepas operasi, hentikan RxOTG melalui Q.'))
    A(step(2, 'Copy dan paste keseluruhan folder operasi RxOTG untuk menghasilkan salinan. Nama seperti “RxOTG - Copy” boleh dibiarkan.'))
    A(step(3, 'Padam folder Logs dalam salinan sahaja. Jangan padam Logs sumber.'))
    A(step(4, 'Upload folder salinan ke Google Drive atau salin ke pemacu USB. Tidak perlu ZIP secara manual.'))
    A(P('Pada PC destinasi', h3))
    A(step(1, 'Download folder daripada Google Drive; Drive membungkusnya sebagai ZIP.'))
    A(step(2, 'Gunakan Extract All. Letakkan folder di lokasi akhir; rename pada peringkat ini jika mahu.'))
    A(step(3, 'Jalankan Cipta Shortcut Desktop.bat. Buka shortcut dan login Monitor QMS jika diminta.'))
    A(P('Logs diwujudkan semula apabila diperlukan. Jika folder dipindah/rename lagi, jalankan helper semula. PC destinasi perlu mencapai QMS dan internet. '
        'Ini untuk klinik/portal yang sama; klinik baharu menggunakan Setup dengan konfigurasi serta portal sendiri.'))

    # ---- troubleshooting ----
    add_section('trouble')
    X(info([
        ('START SETUP tertutup', 'Extract All ZIP penuh. Buka BAT dari folder sebenar. Ralat pelancar kekal dalam tetingkap dan log %TEMP%\\RxOTG-Setup. Jangan ubah polisi keselamatan PC secara kekal.'),
        ('Panduan/komponen tiada', 'Extract All semula ZIP penuh. Jangan jalankan hanya satu fail PS1 yang disalin keluar.'),
        ('Seterusnya tidak aktif', 'Langkah 1: betulkan ruangan bertanda ✕. Langkah 2: tanda ketiga-tiga kotak dan isi alamat portal https:// tanpa path. Baris kelabu di bawah menyatakan apa yang kurang.'),
        ('Folder tidak boleh ditulis', 'Akaun Windows ini tidak dibenarkan menulis di folder itu (biasa pada PC yang dikeraskan). Pilih folder lain, contohnya Desktop atau folder yang dibenarkan pentadbir PC.'),
        ('Amaran folder disegerak', 'Folder berada dalam OneDrive, Google Drive atau serupa. UPDATE_KEY akan disalin ke awan. Pilih folder lain atau minta pentadbir mengecualikan folder daripada segerak.'),
        ('Bahagian maklum balas tidak mahu dipaparkan', 'Buka Editor, bahagian Maklum balas: nyahtanda kotaknya dan simpan. Bahagian itu hilang sepenuhnya daripada portal. Tanda semula dan tukar pautan bila perlu.'),
        ('Key ditolak', 'Pastikan UPDATE_KEY jenis Secret pada Worker yang betul dan telah dideploy. Gunakan key daripada utiliti yang berkaitan dengan folder operasi ini.'),
        ('Portal tidak dapat dihubungi', 'Semak URL asal HTTPS tanpa /editor, internet dan akses rangkaian. Ralat internet bukan bukti key salah.'),
        ('DB / konfigurasi belum lengkap', 'Pastikan binding bernama DB kepada database yang betul. Semak nama farmasi, dan deploy kod Worker baharu yang dijana untuk klinik ini.'),
        ('Portal masih kod lama', 'Gantikan kod Worker sedia ada dengan kod Worker 2.0 daripada Kod &amp; Key Portal dan deploy; refresh portal, kemudian klik Semak semula.'),
        ('Tetingkap Setup terpotong atau terlalu besar', 'Setup menyesuaikan saiz tetingkap dengan skrin (100% hingga 200%, termasuk komputer riba 1366x768). Pada skrin pendek, kawasan langkah boleh digulung dan butang Kembali serta Seterusnya sentiasa kelihatan. Jika masih terpotong, kecilkan Scale dalam Settings > System > Display dan buka Setup semula.'),
        ('Jana folder gagal', 'Folder operasi lama tidak diganti. Konfigurasi persediaan dikekalkan. Tutup utiliti key jika konfigurasi sedang diubah, betulkan ralat dan klik Semak semula, kemudian Seterusnya.'),
        ('Folder belum siap', 'Tunggu skrin Siap sebelum menggunakan folder RxOTG. Jika gagal, betulkan ralat dan cuba Jana folder RxOTG semula.'),
        ('Shortcut/ikon tidak tepat', 'Letakkan RxOTG di lokasi akhir, pastikan fail ICO ada, kemudian jalankan helper semula. BAT asal kekal sebagai alternatif.'),
        ('Bridge belum bersambung', 'Login pada Monitor khusus; semak IP QMS dan Logs. Jika Windows menolak akses port, rujuk pentadbir PC untuk kebenaran setempat.'),
    ], w1=130))
    A(P('Jika dua PC menggunakan portal sama, hentikan PC lama melalui Q dahulu. Selepas crash/terputus, pemilikan luput 60 saat selepas penghantaran sah terakhir. Tiada butang ambil alih.'))


build(out, 'Panduan Pemasangan & Setup', 'Panduan Pemasangan & Setup', 'RxOTG 2.0 / Panduan pengguna', SECTIONS, 'RxOTG - Panduan Pemasangan & Setup', story_fn)
print('built', out)
