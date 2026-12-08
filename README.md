# Datarul kurulum kılavuzu

Bu sayfa Datarul platformunun bir Linux sunucuya ilk kurulumunu ve toolkit güncellemesini anlatır.
Kurulum dosyaları (`prepare-installation.sh`, `bootstrap.sh`, `deploy.sh` ve `toolkit/`) Datarul'un
verdiği toolkit imajının içindedir ve imajdan alınır. Bu depo yalnız kılavuzu tutar; klonlanmaz ve
kurulum dizini olarak kullanılmaz. Sunucuda Git, Python veya sürekli internet erişimi gerekmez.

## Ön koşullar

- Linux, Bash 4.1 veya üstü (RHEL 9'da 5.1), Docker Engine ve Docker Compose eklentisi.
- Host araçları: `flock` (util-linux), `getent`, `groupadd`, `usermod`. Python gerekmez; toolkit'in
  Python kodu imajın içinde ağsız çalışır.
- Dosya sistemi POSIX ACL desteklemelidir (ext4, xfs). Ayrı bir ACL paketi gerekmez.
- x86-64 sunucuda işlemci x86-64-v2 komut setlerini (SSE4.2, POPCNT) desteklemelidir. Sanal makinede CPU
  tipi `host` veya `x86-64-v2-AES` olmalıdır (`kvm64` ve `qemu64` yetmez). CPU tipi değiştiğinde VM
  kapatılıp açılır; yeniden başlatmak yetmez.
- Docker'ın SELinux desteği (`selinux-enabled`) kapalı olmalıdır; Docker'da varsayılan budur. Host
  SELinux `Enforcing` modunda olabilir. Ayar açıksa `prepare-installation.sh` ve
  `./deploy.sh check-requirements` hata verir ve kapatma komutlarını yazar.
- Varsayılan kurulum ortak `datarul` grubuyla yapılır ve rootful Docker ister. Kurum sunucuda root veya
  sistem değişikliğine izin vermiyorsa kurulum tek operatörle, operatörün rootless Docker'ıyla yapılır
  (bkz. [Tek operatörlü kurulum](#tek-operatörlü-kurulum-rootless-docker)). Rootless Docker ortak grupla
  kullanılamaz.
- Kurumun registry'sine (ör. Nexus) `docker login` yapılmış, kurum CA'sı Docker'a tanıtılmış olmalıdır.
  Kurulum script'leri login yapmaz ve kimlik bilgisi istemez.
- Docker ve containerd veri dizinleri yeterli boş alanı olan diskte bulunmalıdır.

## Dizin düzeni

Kurumun ayırdığı disk altında standart düzen:

```text
/data/datarul/
├── install/
│   ├── bootstrap.sh            toolkit'i imajdan çıkarır
│   ├── deploy.sh               tek giriş: ./deploy.sh <komut>
│   ├── update-image-versions.sh
│   ├── .env                    kurulum ayarları ve secret'lar
│   ├── mapping.yaml            imaj adresleri ve sürümleri
│   ├── toolkit/                Datarul tarafından yönetilir, her sürümde bütünüyle yenilenir
│   └── state/                  sertifika, TLS, log ve çalışma durumu; sürüm yükseltmesi dokunmaz
├── uploads/
└── backups/
```

## İlk kurulum

Datarul'un verdiği toolkit imajı referansını bir değişkene yazın. Sürümü sabit bir tag
(`1.0.<n>`) ya da `:<sürüm>@sha256:<digest>` biçimini kullanın:

```bash
IMG='<registry>/datarulplatform/setup-tui:<sürüm>'
docker pull "$IMG"
```

### 1. Grup ve dizinleri hazırlayın (yönetici)

`prepare-installation.sh` dosyasını imajdan alın ve yönetici olarak çalıştırın. `--user` ile kurulumu
yönetecek her operatörü verin:

```bash
docker run --rm --network none "$IMG" print prepare-installation > prepare-installation.sh
sudo bash prepare-installation.sh --image "$IMG" --root /data/datarul --user ayse --user mehmet --fresh
```

Script önce planı gösterir ve onay ister. Planı değişiklik yapmadan görmek için `--check` (yalnız
kontrol) veya `--dry-run` (çalışacak komutların listesi) kullanabilirsiniz. `--root` verilmezse
`df -h` çıktısını gösterir ve en çok boş alanı olan yerel diski önerir.

Script şunları yapar:

- `datarul` grubunu oluşturur ve operatörleri bu gruba ekler.
- Kökte `install/`, `install/state/`, `uploads/` ve `backups/` dizinlerini ortak grup izinleriyle
  hazırlar. `uploads/` uygulamanın kullanıcısına (UID 1500) verilir.
- Yeni kurulumda (`--fresh` veya disk önerisi) her operatörün `~/datarul` bağlantısını kurulum köküne
  yönlendirir. Bu yolda başka bir dosya veya dizin varsa hiçbir değişiklik yapmadan durur.

Dosya işlemleri `--image` ile verilen imajda ağsız çalışır; container'a yalnız kurulum kökünün üst
dizini bağlanır. Script aynı girdilerle tekrar çalıştırılabilir.

### Tek operatörlü kurulum (rootless Docker)

Yönetici aşağıdakileri bir kez hazırlar; sonraki tüm işlemler operatörle ve sudo'suz yapılır:

- Operatör için rootless Docker (`dockerd-rootless-setuptool.sh install`) ve oturum açılmadan çalışması
  için `loginctl enable-linger <operatör>`.
- Docker veri alanı ve kurulum kökü yeterli boş alanı olan diskte, operatöre ait olmalıdır.
- Web arayüzünün 80/443 portları için kalıcı çekirdek ayarı:

  ```bash
  echo 'net.ipv4.ip_unprivileged_port_start=80' | sudo tee /etc/sysctl.d/90-datarul-rootless.conf
  sudo sysctl --system
  ```

  `rootlesskit` dosyasına `cap_net_bind_service` vermek de çalışır, ancak bu izin her Docker paket
  güncellemesinde silinir ve arayüz açılmaz. `./deploy.sh check-requirements` iki durumu da denetler.

Operatör, 1. adım yerine şunu çalıştırır:

```bash
docker run --rm --network none "$IMG" print prepare-installation > prepare-installation.sh
bash prepare-installation.sh --single-operator --image "$IMG" --root /data/datarul --fresh
```

Ortak grup oluşturulmaz. `uploads/` uygulamanın kullanıcısına (UID 1500) verilir; operatör dosyalara
kendi grubu üzerinden erişir. Ardından 2. adımdan devam edilir; grup üyeliği olmadığı için oturumu yeniden
açmak gerekmez.

### 2. Toolkit'i çıkarın (operatör)

Grup üyeliğinin geçerli olması için operatör SSH oturumunu kapatıp yeniden açar. Ardından operatör
kullanıcısıyla:

```bash
docker run --rm --network none "$IMG" print bootstrap > /data/datarul/install/bootstrap.sh
bash /data/datarul/install/bootstrap.sh "$IMG" /data/datarul/install
```

`bootstrap.sh` yalnız toolkit imajını alır ve `install/` dizinine çıkarır. Login, ayar sihirbazı veya
deploy çalıştırmaz. Sabit sürüm ya da digest yerelde varsa imaj yeniden indirilmez.

### 3. Ayarlar ve ilk dağıtım

Sonraki işlemler `install/` dizininde `./deploy.sh` ile yapılır:

```bash
cd /data/datarul/install
./deploy.sh set-env              # ayarlar; mapping.yaml yoksa imaj sürümlerini sorar
./deploy.sh check-requirements   # host, ayar ve imaj ön koşulları
./deploy.sh install-infra        # ilk kurulumda veritabanı, RabbitMQ ve Redis
./deploy.sh run                  # uygulamaların tam dağıtımı
./deploy.sh help                 # bütün komutlar
```

Sertifikalar `state/cert/`, TLS dosyaları `state/ssl/` altına konur.

## Toolkit güncellemesi

Kurulu toolkit sürümü `mapping.yaml` dosyasındaki `images.toolkit` girdisidir. Yeni sürüm için bu
girdinin `tag` (ve varsa `digest`) değerini Datarul'un verdiği değerle güncelleyin, ardından `install/`
dizininde bootstrap'ı argümansız çalıştırın:

```bash
./bootstrap.sh
```

Her güncelleme `toolkit/` dizinini ve kökteki `bootstrap.sh`, `deploy.sh`,
`update-image-versions.sh` dosyalarını imajdakiyle yeniler. `.env`, `mapping.yaml`, `state/` ve kullanıcı
verileri değişmez.

## Önceki kurulumlar

Önceden `install/` dizini bu deponun klonu olabiliyordu ve `bootstrap.sh` buradan alınıyordu. Artık
`bootstrap.sh` toolkit imajındadır; mevcut kurulumda `./bootstrap.sh` ile yapılan ilk güncelleme onu
da yeniler. Kurulum dizinindeki `.git` klasörü artık kullanılmaz; bu dizinde `git pull` çalıştırmayın.
