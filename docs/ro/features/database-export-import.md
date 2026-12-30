# Export, import și copie de siguranță a bazei de date

[← Înapoi la cuprins](../README.md)

Tot ce știe aplicația — peșteri, locuri, hărți, ture, înregistrări de
documente — se află într-un singur fișier de bază de date, cu imaginile
documentelor și ale hărților alături. Această pagină acoperă ecranele care
copiază tot acest set de pe dispozitiv și îl pun la loc:
**Setări → Export / Import Date** și **Setări → Baza de date**.

Etichetele folosite mai jos sunt cele în limba română. Aplicația pornește
în română; limba se schimbă din **Setări → General → Limba aplicației**.

## Ce cale folosiți

Aplicația are două moduri destul de diferite de a muta datele, iar ele nu
sunt interschimbabile.

| | **Export / Import Date** | **Sincronizare manuală** |
|---|---|---|
| Arhiva conține | o copie a întregii baze de date, plus fișierele media | câte o linie pentru fiecare înregistrare, plus istoricul modificărilor |
| Reconstruirea unui dispozitiv de la zero | da — **Înlocuire totală** | nu |
| Schimb de rutină în echipă | greoi — întreabă la fiecare ciocnire | da — câștigă cea mai recentă modificare, fără întrebări |
| Ștergerile făcute în altă parte | nu se aplică niciodată | se reiau pe dispozitivul dumneavoastră |
| Acoperă beaconurile, utilizatorii, șabloanele | doar la **Înlocuire totală** | da |

Folosiți **Export / Import Date** pentru copii de siguranță, pentru mutarea
pe un telefon nou și pentru a da cuiva care pornește de la zero un set
complet de date. Folosiți
[Sincronizarea manuală și istoricul modificărilor](sync-and-change-log.md)
pentru schimbul dus-întors dintre ture și
[Sincronizarea FTP](ftp-sync.md) când un server face acel schimb în locul
dumneavoastră.

## Ce călătorește și ce nu

Aproape totul poate fi împachetat și schimbat, dar există trei excepții
care merită știute înainte să vă bazați pe o arhivă drept copie de
siguranță.

- **Fotografiile atașate tagurilor BLE** (făcute în Administrare
  tag-uri, vedeți [Beaconuri BLE](ble-beacons.md)) sunt păstrate ca
  fișiere imagine obișnuite lângă baza de date și nu ajung în *nicio*
  arhivă. Rămân pe dispozitivul care le-a făcut.
- **Istoricul senzorilor Ruuvi** descărcat de pe un tag se află în
  interiorul fișierului bazei de date, așa că supraviețuiește unui import
  **Înlocuire totală** sau unei restaurări brute a bazei de date, dar
  **Îmbinare cu datele existente** și sincronizarea manuală îl ignoră
  amândouă. Ca să îl dați cuiva, folosiți **Exportă CSV** din ecranul de
  istoric — vedeți [Senzori Ruuvi](ruuvi-sensors.md).
- **Înregistrările tagurilor** — care tag este fixat în care loc —
  călătoresc cu fișierul bazei de date, așa că ajung cu oricare dintre
  modurile de import și cu sincronizarea manuală.

## Exportarea

### O arhivă (baza de date plus fișierele media)

**Setări → Export / Import Date → Exportă Arhivă**. Aplicația construiește
un singur zip numit după momentul în care l-ați făcut, de exemplu
`speleo_loc_2026-09-01_14-32-07.zip`. Pe Android se deschide apoi dialogul
de salvare al dispozitivului, cu acel nume deja completat, iar
dumneavoastră spuneți unde ajunge fișierul — dacă renunțați acolo, nu se
salvează nimic. Pe iOS și pe desktop alegeți în schimb mai întâi dosarul
de destinație. Înăuntru se află baza de date, fișierele media pe care
le-ați cerut și un mic manifest care descrie exportul. Fișierele mai mari
de 32 MB intră necomprimate: sunt filme, fotografii și scanări ale căror
formate sunt deja comprimate, iar lăsarea lor așa cum sunt păstrează
aplicația receptivă și memoria ocupată mică, oricât de mare ar fi exportul.

La **Setări export**, trei comutatoare controlează ce intră în arhivă; un
al patrulea apare doar în versiuni speciale. Primele două sunt pornite
când deschideți ecranul.

| Comutator | Efect |
|---|---|
| **Include fișiere documentație** | Adaugă fotografiile, schițele și PDF-urile atașate peșterilor și locurilor. |
| **Include imagini hărți** | Adaugă imaginile scanate din spatele hărților dumneavoastră. |
| **Export diferențial (doar fișiere noi)** | Reduce fișierele media la cele apărute de la ultimul export complet — vedeți mai jos. |
| **Include parolele conturilor FTP** | Doar în versiuni speciale — vedeți avertismentul de mai jos. |

Deasupra comutatoarelor alegeți între **Toate peșterile**, adică toată baza
de date, descrisă în această secțiune, și **Peșteri alese** — vedeți
[Exportarea unor peșteri alese](#exportarea-unor-peșteri-alese). Pe Android
aplicația nu cere niciodată o permisiune de stocare —
construiește arhiva în privat, apoi deschide dialogul de salvare al
sistemului, unde alegeți destinația, iar dialogul acordă el însuși dreptul
de scriere.

#### Ce este de fapt un export diferențial

**Export diferențial (doar fișiere noi)** *nu* face o bază de date mai
mică. Baza de date iese întotdeauna întreagă. Comutatorul afectează doar
fișierele media atașate și împachetează doar fișierele de documentație și
imaginile de hărți **adăugate** de la ultimul dumneavoastră export
*complet*.

Două consecințe îi prind pe oameni pe picior greșit:

- Înlocuirea unei imagini pe loc nu o face „fișier nou”. O hartă rescanată
  care refolosește vechiul nume de fișier nu intră în exportul
  diferențial.
- Un export diferențial nu mută reperul. Următorul dumneavoastră export
  diferențial este tot măsurat față de același export complet, nu față de
  cel diferențial pe care tocmai l-ați făcut.

Un export complet devine reper abia după ce a fost salvat unde l-ați ales:
dacă anulați dialogul de salvare sau salvarea eșuează, reperul rămâne unde
era. Reperul este momentul în care exportul a *început*, așa că un fișier
adăugat cât timp rula un export lung intră în următorul diferențial.

Așadar un export diferențial este o comoditate pentru a-i completa datele
unui coleg care are deja arhiva completă de luna trecută. Nu este o copie
de siguranță.

#### Comutatorul pentru parolele FTP

**Include parolele conturilor FTP** nu este prezent pe o instalare
normală — apare doar în versiuni speciale de test, iar versiunile
obișnuite refuză oricum să scrie parole într-o arhivă. Acolo unde apare și
este pornit, arhiva poartă datele dumneavoastră de autentificare la server
în formă lizibilă, iar importarea ei pe o altă versiune specială de test
le instalează în [profilurile FTP](ftp-sync.md) salvate ale acelui
dispozitiv fără să întrebe, la **ambele** tipuri de import, Înlocuire și
Îmbinare. Nu dați niciodată o astfel de arhivă nimănui. O versiune
obișnuită ignoră datele de autentificare dintr-o astfel de arhivă și
importă restul.

Aceeași regulă se aplică și invers: importați arhive doar de la oameni
cărora le-ați încredința propriile date de autentificare la server.

### Exportarea unor peșteri alese

Ca să dați o peșteră, sau câteva, altui club, alegeți **Peșteri alese** în
partea de sus a secțiunii **Setări export**, atingeți **Nicio peșteră aleasă
încă**, bifați peșterile din listă (caseta de căutare caută în numele
peșterilor și ale zonelor de suprafață) și apăsați **Gata**. Pagina numește
apoi peșterile care urmează să plece de pe telefon. Până nu alegeți una,
**Exportă Arhivă** rămâne inactiv. Cele două comutatoare pentru fișiere
media funcționează ca de obicei; exportul diferențial și comutatorul pentru
parolele FTP nu se aplică și dispar.

Fișierul este numit ca orice altă arhivă, cu `_selected` la sfârșit, de
exemplu `speleo_loc_2026-12-28_14-32-07_selected.zip`.

Ce intră, pentru fiecare peșteră aleasă:

- peștera, zona de suprafață în care se află, zonele ei, locurile cu
  codurile lor și înregistrările tagurilor BLE,
- hărțile ei raster, cu punctele de pe ele,
- turele ei, cu punctele lor,
- documentele atașate oricăreia dintre acestea, inclusiv modelele 3D, cu
  stațiile legate de locuri și alegerea modelului implicit,
- utilizatorii numiți ca autori ai acestor înregistrări și niciun altul,
- marcajul pus de serverul clubului pe ce este
  [protejat](#când-conține-peșteri-protejate) dintre ele, ca și telefonul
  care deschide arhiva să avertizeze.

Ce rămâne pe telefonul dumneavoastră:

- tot ce ține de oricare altă peșteră,
- o **tură care a înregistrat și un loc dintr-o peșteră pe care nu ați
  ales-o** — tura întreagă, pentru că jurnalul ei numește acel loc,
- un **document atașat și la o peșteră pe care nu ați ales-o**, sau la un
  loc, o zonă ori o tură a ei,
- documentele neatașate de nimic, șabloanele de raport de tură, setările,
  profilurile și parolele FTP și ale serverului de club, istoricul
  senzorilor Ruuvi,
- istoricul modificărilor, inclusiv ștergerile,
- imaginile pe care serverul de club vi le-a dat fără locația lor sau la
  dimensiuni reduse.

Când au rămas pe dinafară ture sau documente care țin și de altă peșteră,
aplicația spune câte, după ce arhiva a fost salvată. Adăugați și cealaltă
peșteră la selecție dacă le vreți înăuntru.

Aplicația nu poate citi textele în locul dumneavoastră: o descriere, un
jurnal de tură, o notă, o fotografie sau un PDF al unei peșteri alese intră
așa cum este, chiar dacă pomenește altă peșteră. Citiți-le întâi, dacă
lucrul acesta contează.

Un export de peșteri alese nu este o copie de siguranță și nu mută reperul
exportului diferențial.

### O copie brută a bazei de date

**Setări → Baza de date → Exportă baza de date**. Scrie o copie a bazei de
date cu data și ora în nume, de exemplu
`speleo_loc_export_2026-11-28_09-05-07.sqlite` — pe Android și pe desktop
se deschide dialogul de salvare al dispozitivului cu acel nume deja
completat și alegeți unde ajunge; pe iOS alegeți dosarul. Fiecare export
primește un nume propriu, așa că o copie mai veche din același dosar se
păstrează.

Este mică și rapidă, dar nu conține **niciun** fișier de documentație și
**nicio** imagine de hartă. Restaurarea ei pe un dispozitiv care nu are
deja acele fișiere lasă fiecare fotografie și hartă marcată ca lipsă.
Folosiți-o pentru instantanee rapide pe care intenționați să le
restaurați pe **același dispozitiv**.

### Exporturi mai mici, punctuale

Câteva ecrane exportă un singur lucru, nu totul:

- **Generează coduri QR pentru peșteri** produce un PDF sau un zip cu
  imagini — vedeți [Coduri QR](qr-codes.md).
- **Export raport** al unei ture produce un singur fișier de raport —
  vedeți [Rapoarte de tură](trip-reports.md).
- Istoricul Ruuvi are propriul **Exportă CSV** — vedeți
  [Senzori Ruuvi](ruuvi-sensors.md).

### Când conține peșteri protejate

Un server de club (SilexGIS) poate marca o peșteră ca protejată: locația
ei exactă nu este pentru oricine. Când unul dintre exporturile de mai jos
conține o astfel de peșteră, aplicația spune câte sunt înainte să alegeți
unde se salvează, iar **Arată numele** le listează. **Exportă oricum**
continuă; **Anulează** nu salvează nimic. Nu se scoate și nu se estompează
nimic: ce faceți cu fișierul rămâne la alegerea dumneavoastră.

Aceste exporturi întreabă când conțin o peșteră protejată:

- arhiva, copia brută a bazei de date și arhiva de sincronizare. Ele conțin
  mereu toată baza de date, așa că întreabă despre toate peșterile
  protejate de pe telefon. O arhivă cu
  [peșteri alese](#exportarea-unor-peșteri-alese) întreabă doar despre ele;
- fișierele GPX și KML;
- rapoartele și hărțile de tură;
- foile și imaginile cu coduri QR;
- copia unui document legat de peșteră, de o zonă sau de un loc din ea ori
  de o tură acolo. Un document care arată peștera, dar nu este legat de ea,
  nu întreabă.

Aplicația se ia după marcajele primite de la serverul clubului. Nu poate
întreba despre o peșteră despre care serverul
[nu i-a spus nimic](silexgis-sync.md#despre-ce-nu-avertizează-aplicația).

După o actualizare, un export poate spune și că încă nu se știe care peșteri
sunt protejate. Vedeți
[Când încă nu se știe](silexgis-sync.md#când-încă-nu-se-știe-care-peșteri-sunt-protejate).

Celelalte exporturi nu întreabă. Fișierul CSV al senzorilor Ruuvi nu numește
nicio peșteră. Copia oferită
[când aplicația nu poate porni](#când-aplicația-nu-poate-porni) nu poate
privi în baza de date. Vedeți
[Peșteri protejate](silexgis-sync.md#peșteri-protejate) pentru originea
acestui marcaj.

## Importul unei arhive

**Setări → Export / Import Date → Importă Arhivă**, apoi alegeți zip-ul.
Există un singur buton pentru ambele moduri; aplicația întreabă pe care îl
vreți *după* ce ați ales fișierul.

Dialogul **Mod import** oferă:

- **Înlocuire totală** — „Înlocuiește baza de date și toate fișierele.
  Aplicația se va reporni.”
- **Îmbinare cu datele existente** — „Îmbină datele importate cu cele
  existente. Puteți rezolva conflictele.”

Această întrebare este pusă doar când dispozitivul dumneavoastră are deja
cel puțin o peșteră. Pe un dispozitiv fără peșteri, arhiva este importată
în modul **Înlocuire totală**, fără a vi se oferi alegerea.

### O arhivă cu peșteri alese

Când arhiva conține doar [peșteri alese](#exportarea-unor-peșteri-alese),
aplicația spune asta, și câte sunt, în loc să întrebe de modul de import. Ea
poate fi doar **îmbinată** — și pe un telefon fără nicio peșteră — pentru că
înlocuirea datelor dumneavoastră cu ea ar șterge toate celelalte peșteri.
Îmbinarea urmează regulile [de mai jos](#îmbinare-cu-datele-existente), iar
cum arhiva nu poartă nicio ștergere, nimic de pe telefon nu se șterge.

Celălalt telefon are nevoie de o versiune a aplicației care cunoaște astfel
de arhive. Una mai veche răspunde **Import eșuat** și nu schimbă nimic.

### Înlocuire totală

O singură confirmare, apoi baza de date din arhivă ia locul celei
dumneavoastră, iar fișierele ei media suprascriu orice fișier cu același
nume. Aplicația repornește. Confirmarea are un buton **Exportă mai întâi o
copie**, care exportă o arhivă completă a ce se află acum pe dispozitiv
(ignorând comutatorul „doar modificările” și alegerea peșterilor) și vă
readuce la întrebare.

**Este distructiv și nu există anulare.** Tot ce se află acum pe
dispozitiv dispare. Exportați întâi o arhivă dacă nu sunteți sigur.

Baza de date din arhivă este verificată înainte să se înlocuiască ceva.
Una care nu este o bază de date SpeleoLoc, este deteriorată sau a fost
salvată de o versiune mai nouă a aplicației (actualizați întâi aplicația)
este refuzată, iar nimic de pe dispozitiv nu se schimbă. Dacă importul
eșuează după aceea, baza de date anterioară este pusă la loc; fișierele
media pe care arhiva le copiase deja peste ale dumneavoastră rămân așa
cum au fost copiate. O înlocuire nu este posibilă cât timp rulează o
sincronizare FTP sau SilexGIS.

Dispozitivul dumneavoastră își păstrează propria identitate printr-o
înlocuire — nu începe să pretindă că este dispozitivul care a făcut
arhiva, iar asta este ceea ce împiedică sincronizarea să se încurce după
aceea. Și setările de [detectare a beaconurilor](ble-beacons.md) rămân
cum erau, așa că o arhivă nu pornește niciodată detectarea.

Își păstrează și propriile [profiluri de server FTP](ftp-sync.md) și
profilul ales implicit; cele din arhivă nu sunt preluate. Parolele salvate
rămân în depozitul securizat al fiecărui dispozitiv, așa că o listă de
profiluri venită de pe alt dispozitiv v-ar putea trimite altfel parola la
un server pe care îl numește ea.

Excepția este un dispozitiv care **nu are încă niciun** profil FTP, cum
este un telefon nou: acesta preia profilurile și profilul implicit din
arhivă, ca să nu fie nevoie să introduceți din nou serverele. Parolele nu
vin niciodată cu ele — deschideți fiecare profil și introduceți-i parola
înainte de prima sincronizare. Orice parolă sau cheie de server SFTP pe
care dispozitivul o mai avea salvată sub unul dintre acele profiluri este
uitată mai întâi, așa că un profil SFTP vă cere să confirmați din nou cheia
serverului la prima conectare. Setul de date de exemplu nu aduce niciodată
profiluri FTP.

[Serverele SilexGIS](silexgis-sync.md) vin din arhivă, dar o autentificare
rămâne valabilă doar pentru un server pe care arhiva îl numește la aceeași
adresă. Dacă un server la care acest dispozitiv era autentificat lipsește
din arhivă sau indică acolo altă adresă, vă autentificați din nou.

### Îmbinare cu datele existente

O îmbinare funcționează exact ca importul unei arhive de
[sincronizare manuală](sync-and-change-log.md): aceleași reguli decid ce
se adaugă, ce se actualizează și ce se șterge. Înregistrările sunt
potrivite după identitatea ascunsă pe care o primește fiecare la creare,
nu după nume — așa că o peșteră care v-a venit mai demult de la un coleg
este recunoscută ca aceeași peșteră, în timp ce două peșteri create
separat pe două telefoane rămân două peșteri, chiar dacă au același titlu.

- O înregistrare pe care nu o aveți este **adăugată**.
- O înregistrare pe care o aveți amândoi, cu același conținut, este lăsată
  neatinsă.
- O înregistrare pe care o aveți amândoi, dar cu conținut diferit, oprește
  importul cu un dialog **Conflict în …**: câmpurile care diferă, când a
  modificat fiecare parte înregistrarea ultima dată și un tabel alăturat
  **Local** / **Din arhivă**.

| Buton | Ce face |
|---|---|
| **Păstrează local** | Păstrează înregistrarea pe care o aveți deja. |
| **Folosește din arhivă** | O înlocuiește cu cea primită. |
| **Păstrează toate local** | Păstrează varianta dumneavoastră la fiecare conflict rămas din acest import. |
| **Folosește toate din arhivă** | Ia varianta primită la fiecare conflict rămas. |
| **Anulează importul** | Oprește și desface tot importul — vedeți mai jos. |

**Păstrează toate local** și **Folosește toate din arhivă** se aplică
fiecărui conflict rămas din tot importul, la toate tipurile de
înregistrări. Dacă închideți dialogul fără să alegeți, înregistrarea
dumneavoastră este păstrată.

O înregistrare nouă al cărei nume îl are deja o înregistrare *diferită*
de-a dumneavoastră — același titlu de loc în aceeași peșteră, creat separat
pe două telefoane — nu este nici adăugată, nici pierdută: este reținută, cu
tot ce atârnă de ea, până decideți în **Sincronizare manuală → Arhivă sincronizare →
Necesită o decizie** (vedeți [Când o înregistrare de aici are deja
numele](sync-and-change-log.md#când-o-înregistrare-de-aici-are-deja-numele)).
Restul arhivei este îmbinat.

#### O îmbinare și șterge

Arhiva duce cu ea ce a șters celălalt dispozitiv, iar o îmbinare repetă
acele ștergeri: o peșteră pe care colegul dumneavoastră a eliminat-o este
eliminată și de pe dispozitivul dumneavoastră, cu excepția cazului în care
ați modificat-o, sau i-ați adăugat ceva, după ce a ștears-o el. Nu sunteți
întrebat nimic. Dacă nu sunteți sigur de o arhivă, exportați întâi
propriile date.

#### Ce aduce o îmbinare

Tot ce duce [sincronizarea manuală](sync-and-change-log.md): peșteri, zone
și locuri, înregistrările tagurilor BLE, hărți și puncte de hartă, fișiere
de documentație și legăturile lor, ture și puncte de tură, utilizatori,
șabloane de raport de tură, setările partajate și istoricul modificărilor.

Rămân în urmă:

- **istoricul senzorilor Ruuvi**,
- setările locale ale dispozitivului, cum ar fi peștera pe care o aveați
  deschisă, profilurile de server FTP și ale serverului clubului și
  arhivele FTP pe care acest dispozitiv le-a descărcat deja. O arhivă nu
  poate schimba aceste setări, nici măcar una modificată de mână în acest
  scop.

O arhivă făcută de o versiune *mai nouă* a aplicației este refuzată;
actualizați întâi aplicația. Una făcută de o versiune mai veche este adusă
la zi pe parcursul importului.

#### Fișierele media nu sunt niciodată suprascrise de o îmbinare

O îmbinare copiază o fotografie, o schiță sau o imagine de hartă din
arhivă doar când pe dispozitivul dumneavoastră nu există deja un fișier cu
acel nume. Un fișier primit care are același nume cu unul de-al
dumneavoastră este omis — așa că, dacă cineva a refotografiat o poză sau a
reexportat o imagine de hartă sub același nume, păstrați poza veche, iar
numărul de la **Fișiere copiate** iese mai mic decât vă așteptați.
Singura excepție este un fișier de pe dispozitivul dumneavoastră mai scurt
decât copia din arhivă, atunci când înregistrarea fotografiei sau a
hărții, după îmbinare, indică exact mărimea copiei din arhivă: așa rămâne
un fișier copiat pe jumătate de un import întrerupt într-o versiune mai
veche a aplicației, iar îmbinarea îl înlocuiește cu cel întreg. În rest, doar **Înlocuire totală** suprascrie
fișierele media. Un document modificat în
editorul de text, de text formatat, audio sau de imagini al aplicației
este salvat sub un nume de fișier nou, așa că noul conținut ajunge.

#### Rezumatul Import Complet

Când o îmbinare se termină, un dialog **Import Complet** raportează patru
numere: **Înregistrări importate** (adăugate), **Înregistrări omise**
(neschimbate, păstrate local sau neaduse pentru că ce le conține a
dispărut), **Înregistrări suprascrise** (actualizate) și **Fișiere
copiate** — plus un al cincilea, **Așteaptă o decizie (Sincronizare manuală)**, când
există înregistrări reținute pentru dumneavoastră. Dacă ceva a mers prost
pe parcurs — un fișier care nu s-a putut copia, un utilizator potrivit cu
unul de-al dumneavoastră după numele de utilizator — dedesubt sunt listate
cu portocaliu până la zece **Avertismente**, cu un rând „… și N în plus”
dacă au fost și altele.

#### Anularea unei îmbinări

**Anulează importul** desface toate modificările de înregistrări pe care
le făcuse importul; primiți un scurt mesaj „Import anulat” și niciun
rezumat. Fișierele media și profilurile FTP nu sunt atinse, pentru că acei
pași rulează după înregistrări.

## Restaurarea unui fișier brut de bază de date

**Setări → Baza de date → Restaurează baza de date din fișier**. Cere
întâi o confirmare (cu un buton **Exportă mai întâi o copie**), apoi deschide un selector de fișiere care acceptă doar
fișiere `.sqlite` și `.db` — o arhivă zip nu poate fi aleasă aici. Pentru
a restaura totul dintr-o arhivă, folosiți în schimb **Export / Import Date
→ Importă Arhivă → Înlocuire totală**.

Baza de date scoasă dintr-o arhivă cu peșteri alese este refuzată aici: ar
face să dispară celelalte peșteri ale dumneavoastră.

Fișierul ales înlocuiește apoi baza de date curentă, iar aplicația
repornește. Dispozitivul dumneavoastră își păstrează propria identitate și
profilurile de server FTP — sau, dacă nu avea niciunul, le preia pe cele ale
bazei de date restaurate, fără parole, ca la o înlocuire — iar
autentificările SilexGIS urmează aceeași regulă ca la o înlocuire. Orice fișiere de documentație sau imagini de hărți la care se referă baza
de date restaurată trebuie să fie deja pe dispozitiv, altfel vor apărea ca
lipsă.

Fișierul este verificat întâi, ca la o înlocuire: unul care nu este o
bază de date SpeleoLoc, este deteriorat sau a fost salvat de o versiune
mai nouă a aplicației este refuzat fără să se schimbe nimic, iar o
restaurare care eșuează pe parcurs pune la loc baza de date anterioară.
Dacă nici punerea la loc nu reușește, aplicația spune asta și nu lucrează
cu nicio bază de date până când o închideți și o deschideți din nou;
pornirea următoare pune la loc baza de date anterioară.

**Odată reușită, restaurarea este ireversibilă.** Baza de date pe care o
aveați este ștearsă, nu arhivată.

## Când aplicația nu poate porni

Dacă ceva oprește SpeleoLoc la pornire — o bază de date pe care nu o poate
deschide, o memorie prea plină pentru a scrie în ea — aplicația arată un
ecran **SpeleoLoc nu a putut porni** în loc să rămână pe ecranul de
pornire. Spune pe înțeles ce nu a mers, cu detaliile tehnice ascunse sub
**Detalii**, și oferă:

- **Exportă fișierul bazei de date** — salvează o copie a fișierului brut
  al bazei de date prin același dialog de salvare ca **Exportă baza de
  date**, ca să nu se piardă nimic orice ați face după aceea. Când o
  restaurare sau o înlocuire a fost întreruptă, copia este a bazei de date
  pe care o aveați înainte, cea pe care aplicația încearcă să o pună la loc.
- **Reîncearcă** — încearcă din nou pornirea, de exemplu după ce ați
  eliberat spațiu.
- **Resetează datele aplicației** — oferit doar când fișierul bazei de
  date este deteriorat sau nu este deloc o bază de date. Șterge baza de
  date, iar aplicația
  pornește goală. Întreabă întâi, spune ce se va șterge și oferă
  **Exportă întâi**. Fotografiile și documentele deja salvate pe
  dispozitiv nu se șterg și nici o bază de date anterioară lăsată în
  așteptare de o restaurare întreruptă: rămâne pe dispozitiv sub alt nume.
  O astfel de copie pusă deoparte se șterge la o pornire ulterioară, după
  ce are peste 30 de zile și există una mai nouă; cea mai recentă se
  păstrează întotdeauna.

O bază de date salvată de o versiune mai nouă a aplicației are propriul
mesaj: actualizați aplicația și baza de date se deschide așa cum este. O
bază de date care nu este deteriorată, dar nu a putut fi deschisă sau adusă
la zi pentru această versiune, are și ea unul: nu s-a modificat nimic în
ea, iar o versiune ulterioară a aplicației ar putea să o deschidă.
**Resetează datele aplicației** nu este oferit în niciunul dintre aceste
cazuri, nici când memoria este plină sau altceva decât baza de date a oprit
pornirea: ștergerea
bazei de date v-ar pierde datele fără să ajute aplicația să pornească.

## Reinițializarea bazei de date

Ultimul buton din **Setări → Baza de date**, cu contur roșu —
**Reinițializați baza de date**, care șterge tot și lasă o bază de date
goală. Versiunile de dezvoltare adaugă dedesubt un al doilea,
**Reinițializează baza de date cu date de test**, care șterge tot și
încarcă setul de date exemplu inclus în aplicație.

Fiecare întreabă de două ori: o primă confirmare, apoi una formulată fără
menajamente, care avertizează că toate datele vor fi șterse. Ambele au un buton **Exportă
mai întâi o copie**, care salvează un instantaneu al bazei de date și vă
readuce la întrebare. După aceea aplicația repornește. Nimic nu este
salvat în locul dumneavoastră, în afara acestui buton. Limba
aplicației, tema ei și profilurile de server FTP se păstrează. Într-o versiune de
dezvoltare care nu a primit setul de date exemplu, butonul pentru date de
test spune asta și nu vă atinge datele; o reinițializare care eșuează pe
parcurs pune la loc baza de date anterioară.

## Încărcarea setului de date de test gata făcut

Într-o versiune de dezvoltare, în partea de jos a **Setări → Export /
Import Date** se află o secțiune **Date de test**, cu butonul **Descarcă
date de test**. Acesta aduce un set de date exemplu de acolo de unde a
fost îndreptată această versiune — de obicei o descărcare de pe internet —
și îl instalează ca **înlocuire completă**: peșterile, hărțile și
documentele aflate acum pe dispozitiv sunt întâi șterse definitiv. Sunteți
avertizat o dată — dar numai dacă aveți ceva de pierdut — iar aplicația
repornește după aceea.

Aplicația publicată nu are deloc o secțiune **Date de test** pe această
pagină. Secțiunea există doar în versiunile de dezvoltare, unde afișează o
notă portocalie care spune că URL-ul arhivei cu date de test nu este
configurat, dacă acelei versiuni nu i s-a dat nicio sursă de date de test.

## Executantul de comenzi SQL

Într-o versiune de dezvoltare și doar când modul de depanare este pornit,
în partea de jos a **Setări → Baza de date** apare un buton suplimentar
**Deschide executant comenzi SQL**. Aplicația publicată nu îl conține, așa
că pornirea modului de depanare nu îl va scoate la iveală. Acesta trimite
comenzi brute direct către baza de date, fără confirmare și fără plasă de
siguranță. Există pentru diagnosticarea unei probleme cu ajutorul unui
dezvoltator. Nu este nimic aici de care un speolog să aibă nevoie în
utilizarea normală, iar o singură comandă scrisă greșit poate distruge
date pe care nicio copie de siguranță nu le acoperă.

## Obiceiuri de copii de siguranță care funcționează

1. **Înainte de orice lucru riscant** — o reinițializare, un
   [import CSV](csv-import.md) mare, încercarea unei versiuni noi —
   exportați o arhivă completă cu ambele comutatoare de fișiere media
   pornite și păstrați-o datată. Numele fișierului poartă deja data și
   ora.
2. **Țineți arhiva în afara dispozitivului.** O copie de siguranță care
   trăiește doar pe telefonul scăpat în sifon nu este o copie de
   siguranță.
3. **Înainte de a intra în subteran**, asigurați-vă că fiecare dispozitiv
   din echipă are datele de care are nevoie. Pentru acel schimb folosiți
   [sincronizarea manuală](sync-and-change-log.md), nu un import de
   îmbinare.
4. **Faceți din când în când un export complet**, nu doar exporturi
   diferențiale — un export diferențial nu înseamnă nimic fără exportul
   complet față de care a fost măsurat.
5. **Nu partajați niciodată o arhivă făcută de o versiune care oferă
   comutatorul pentru parolele FTP.**

## Vezi și

- [Partajarea datelor între echipe](../workflows/sharing-data.md)
- [Sincronizarea manuală și istoricul modificărilor](sync-and-change-log.md)
- [Sincronizare FTP](ftp-sync.md)
- [Setări](settings.md)
- [Documente](documents.md)
- [Senzori Ruuvi](ruuvi-sensors.md)
