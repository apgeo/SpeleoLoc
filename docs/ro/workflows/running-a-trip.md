# Flux de lucru: desfășurarea unei ture

[← Înapoi la cuprins](../README.md)

O **tură** înregistrează o singură sesiune de speologie într-o singură
peșteră: când a început, locurile la care ați ajuns și în ce ordine, un
jurnal pe care aplicația îl scrie în locul dumneavoastră și documentele
făcute pe parcurs. Pagina de față parcurge tot procesul, de la parcare
până la raportul final.

## Când merită începută o tură

Începeți o tură când vreți:

- un **traseu** desenat punct cu punct pe hărțile raster ale peșterii;
- o **listă cu marcaje de timp** a locurilor la care ați ajuns;
- un **raport ODT sau DOCX** generat ulterior;
- documentele făcute în subteran grupate cu sesiunea.

Dacă vreți doar să consultați date existente sau să atașați o
fotografie la un loc, nu aveți nevoie de o tură — vedeți
[Navigarea în subteran](navigating-underground.md).

## O singură tură deodată, pentru toată aplicația

SpeleoLoc urmărește **o singură tură activă în toate peșterile**, nu
câte una pentru fiecare peșteră. Cât timp o tură este în desfășurare:

- **Începe tura** dispare din meniul **⋮** al fiecărei peșteri, inclusiv
  al celorlalte;
- ecranul **Ture trecute / active** al altei peșteri arată în
  continuare tura în desfășurare, deși ea aparține unei alte peșteri.

Cât timp o tură este deschisă, o **bandă de stare** stă în partea de
sus a fiecărui ecran, deasupra barei de titlu a ecranului. Ea afișează
**Se înregistrează** — verde, cu un punct rotund — sau **În pauză** —
galben-portocalie, cu semnul de pauză — urmat de cât timp a înregistrat
tura și câte puncte are. Un semn Bluetooth la capătul ei înseamnă că
detectarea beaconurilor este pornită. Atingeți banda ca să deschideți
tura. În capătul ei din dreapta sunt două butoane mari: semnul de
scaner este **Înregistrează puncte** (vedeți mai jos), iar ultimul este
**Pauză** / **Continuă**. Banda rămâne cât timp tura este deschisă și nu poate fi
ascunsă.

Meniul **⋮** al aplicației (sertarul care intră dinspre marginea
dreaptă) are aceleași comenzi jos: cardul turei conține **Vezi tura**,
**Pauză** / **Continuă** și, separat, la capătul din dreapta, un buton
roșu de oprire.

## Înainte de coborâre

- Importați cea mai recentă arhivă a echipei sau rulați o sincronizare,
  astfel încât locurile și hărțile peșterii să fie la zi. Vedeți
  [Partajarea datelor](sharing-data.md).
- Încărcați dispozitivul și luați o baterie externă.
- Dacă vă veți baza pe beaconuri, porniți detectarea automată înainte de
  a intra — există un comutator rapid în meniul **⋮** al aplicației.
  Vedeți [Beaconuri BLE](../features/ble-beacons.md).
- Verificați ceasul aparatului foto — al telefonului și al unui aparat
  rezistent la apă, dacă luați unul. Pozele pot fi transformate ulterior
  în puncte de tură, la momentele în care au fost făcute, iar un ceas
  greșit le pune în locul greșit pe traseu.
- Dacă vreți raportul chiar în aceeași seară, adăugați întâi un șablon,
  din **Setări → Jurnalul turei → Administrare șabloane** (vedeți
  [Exportarea unui raport](#step-6--export-a-report)).

Dialogul de începere a turei verifică pentru dumneavoastră cea mai mare
parte din acestea: sub ce nume se înregistrează tura, permisiunea
camerei, detectarea beaconurilor, un șablon de raport și când s-a
sincronizat ultima dată telefonul. Vedeți Pasul 1.

<a id="step-1--start-the-trip"></a>

## Pasul 1 — Începeți tura

Din peșteră:

1. Deschideți peștera (**Pagina principală** → apăsați peștera).
   Ajungeți în lista ei de locuri.
2. Deschideți meniul **⋮** și alegeți **Începe tura** (pictograma verde
   de redare). Dacă opțiunea lipsește, o tură este deja în desfășurare
   undeva — opriți-o mai întâi.
3. Se deschide dialogul **Începe tura în** *peșteră*, cu **Titlul turei** deja
   completat: numele peșterii și data de azi, de exemplu
   `Grotte de X 2026/04/22`. Dacă o tură din acea peșteră are deja exact
   acel titlu, aplicația adaugă un contor — ` [2]`, apoi ` [3]` — așa
   încât două ture din aceeași zi nu se ciocnesc niciodată. Înlocuiți
   titlul cu unul mai util dacă doriți; dacă goliți câmpul, rămâne
   sugestia.
4. Sub titlu, cinci rânduri arată dacă sunteți gata de coborâre. Fiecare
   își arată starea printr-o pictogramă și în cuvinte — o bifă când e în
   regulă, un semn roșu când trebuie verificat — și, unde se poate face
   ceva, un buton pentru asta. Apăsarea rândului face același lucru.
   - **Înregistrezi ca:** *utilizator*, cu **Schimbă**, care deschide
     **Setări → Utilizatori**. *Niciun utilizator ales* înseamnă că tura
     s-ar înregistra pe numele nimănui anume.
   - **Camera e permisă**, sau **Camera nu e permisă** cu
     **Permite acum**, care cere permisiunea pe loc. Dacă telefonul nu
     mai întreabă, butonul devine **Deschide setări** și deschide setările
     de sistem ale aplicației.
   - **Detectarea beaconurilor rulează**; **Detectarea beaconurilor e
     oprită**, cu **Pornește**; sau **Detectarea beaconurilor e pornită,
     dar nu rulează**, cu **Setări**, care deschide setările detectării.
     Versiunile fără beaconuri nu afișează acest rând.
   - **Șablon de raport pregătit**, sau **Niciun șablon de raport** cu
     **Adaugă**, care deschide lista de șabloane.
   - **Ultima sincronizare:** *azi, 08:14*, *ieri, 18:02* sau o dată, ori
     **Nicio sincronizare încă**, cu **Sincronizează**: pornește
     sincronizarea FTP/SFTP și îi arată progresul, sau deschide setările
     FTP/SFTP când niciun server nu e configurat încă. O sincronizare mai
     veche de o săptămână e marcată pentru verificare. Când ultima
     sincronizare FTP doar a primit, rândul scrie **Ultima primire:** …
     **Modificările făcute aici nu au fost trimise.**

   Când reveniți după o remediere, rândurile sunt citite din nou. Niciunul
   nu vă oprește: **Începe tura** pornește întotdeauna tura.
5. Apăsați **Începe tura**. Tura începe și aplicația deschide ecranul
   **Ture trecute / active** al peșterii, unde tura în desfășurare apare
   ca un card verde. De acum înainte apare și ca un card la baza
   meniului **⋮** al aplicației, pe fiecare ecran.

Același buton **Începe tura** se află în partea de sus a ecranului
**Ture trecute / active** al peșterii.

### Începerea prin scanarea intrării

Puteți face totul fără să deschideți vreun meniu. Scanați codul QR al
unui loc marcat ca intrare în peșteră și, dacă nu rulează nicio tură,
aplicația întreabă *„Ai scanat o intrare în peșteră. Vrei să începi o
tură nouă?”*, apoi afișează același dialog de începere a turei.

Dacă o tură este deja în desfășurare pentru o **altă** peșteră,
aplicația numește acea peșteră și întreabă dacă îi opriți tura;
răspundeți da, iar apoi vă oferă *„Vrei să începi o tură nouă pentru
această peșteră?”*.

## Pasul 2 — În subteran

Punctele se înregistrează singure:

| Ce faceți | Ce se înregistrează |
|---|---|
| Scanați codul QR al unui loc **din această peșteră** | Un punct de tură, confirmat cu *„Punct adăugat la tură”* |
| Este detectat un **beacon BLE** pentru un loc din această peșteră | Același punct de tură, fără să atingeți telefonul |
| Scanați un loc din **altă** peșteră | Nimic — locul se deschide normal |
| Scanați o **intrare** a acestei peșteri | Aplicația întreabă dacă ieșiți (vedeți mai jos) |

Detectarea prin beacon este cazul fără mâini: cu detectarea automată și
**Continuă detectarea în fundal** pornite (Android), telefonul poate
rămâne în buzunar, iar traseul se completează pe măsură ce treceți pe
lângă fiecare loc cu beacon. Fără detectarea în fundal, și întotdeauna pe
iPhone, detectarea se oprește când ecranul se blochează, așa că țineți
aplicația pe ecran. Pe ecran primiți
*„Loc detectat: …”*, urmat de *„Punct adăugat la tură”*; în fundal,
același lucru sosește ca notificare, care adaugă *„Punct adăugat la
tură”* doar dacă a fost înregistrat un punct.

Același loc poate fi înregistrat de mai multe ori — fiecare scanare sau
detectare este un punct propriu, așa că un traseu dus-întors arată
ambele treceri.

### Înregistrarea punctelor etichetă după etichetă

Când înregistrați traseul etichetă cu etichetă, apăsați **Înregistrează
puncte** pe rândul de butoane al ecranului turei sau semnul de scaner de
pe banda de stare, din orice ecran. Scanerul se deschide
și rămâne deschis: fiecare etichetă ținută în fața lui este înregistrată
imediat, iar vederea camerei arată locul și numărul lui în tură —
*„Sala 3 · punctul 8”* — cam două secunde, apoi așteaptă eticheta
următoare. Nu se deschide nimic altceva, așa că o serie întreagă de
puncte nu costă nicio navigare. Apăsați **Înapoi** când ați terminat.

În acest mod se caută numai locurile din peștera turei. O etichetă care
nu se potrivește cu niciunul, sau una citită cât tura e pe pauză, este
semnalată în scaner cu **Reîncearcă** (și **Continuă** cât tura e pe
pauză); nu se înregistrează nimic. O etichetă rămasă în fața camerei
după ce a fost înregistrată nu este înregistrată a doua oară, nici două
etichete alăturate pe care camera le citește pe rând; o etichetă
înregistrează un punct nou abia după ce a stat cam opt secunde în afara
camerei, ca atunci când reveniți în același loc. Un cod scris cu
**Scrie codul** este înregistrat întotdeauna. Scanarea
intrării întreabă dacă ieșiți, ca mai jos; încheierea turei acolo
închide și scanerul.

Dacă scanați în schimb din vizualizatorul de hărți, fiecare loc se
deschide în locul vizualizatorului din care ați scanat, așa că ecranele
nu se adună în urma dumneavoastră.

Acolo unde scanarea e incomodă — mănuși, noroi, o etichetă prea sus ca
să ajungeți la ea cu telefonul — o fotografie a etichetei este o soluție
de rezervă bună: după tură, **Puncte din poze** citește etichetele din
fotografiile dumneavoastră și adaugă punctele la momentele în care au
fost făcute (vedeți
[Completarea a ceea ce lipsește](#filling-in-what-is-missing)).

### Documentele făcute în timpul turei

Fiecare document creat cât timp tura înregistrează — fotografie, notă
audio, notă text — este legat atât de tură, cât și de locul său, iar
jurnalul turei primește o linie pentru el. Niciun ecran nu listează
documentele unei ture, dar legătura se păstrează și circulă odată cu
sincronizarea și cu exportul. Vedeți
[Documente](../features/documents.md).

### Verificarea progresului fără a lăsa din mână ce faceți

Priviți banda de stare din partea de sus a ecranului: arată dacă tura
înregistrează, de cât timp și câte puncte are. Pentru mai mult,
deschideți meniul **⋮** al aplicației și priviți cardul de jos. Arată
titlul turei, peștera, de cât timp sunteți în subteran, numărul total de
puncte și ultimele cinci, cu ora la care au fost înregistrate.

### Pauza

Apăsați **Pauză** — pe banda de stare, pe cardul turei, pe rândul de
butoane al ecranului turei sau pe ecranul **Ture trecute / active** — ca
să opriți înregistrarea în timpul unei pauze la suprafață sau al unei
galerii laterale pe care nu o vreți pe traseu. Banda devine
galben-portocalie și afișează **În pauză**; cardul și eticheta de
rezumat devin portocalii și afișează **Tură în pauză**. **Continuă** repornește
înregistrarea. Scanările și detectările de beaconuri din timpul pauzei
răspund cu *„Tură în pauză — punctul nu a fost înregistrat”*, cu un
buton **Continuă** pe mesaj, așa că o pauză uitată se vede la
următoarea scanare.

Două lucruri de știut despre pauză:

- **Supraviețuiește repornirii aplicației**. Dacă aplicația este
  închisă, oprită de telefon sau telefonul repornește în timpul pauzei,
  tura revine **în pauză** — portocalie — până apăsați **Continuă**.
- Nu lasă **nicio urmă în jurnalul turei**, așa că înregistrarea finală
  nu arată unde au fost pauzele.

## Pasul 3 — Opriți tura

1. Apăsați butonul roșu **Oprește**. Se află pe rândul de butoane al
   ecranului turei, pe ecranul **Ture trecute / active** al peșterii și
   pe cardul turei din meniul **⋮** al aplicației.
2. Ecranul turei și cardul din sertar întreabă *„Închei tura din
   <peșteră>?”* — apăsați **Închei tura**. **Continuă înregistrarea**,
   butonul evidențiat, lasă tura să ruleze. Ecranul **Ture trecute /
   active** întreabă *„Oprești înregistrarea acestei ture?”*.

La ieșire puteți în schimb să scanați codul QR al intrării: aplicația
întreabă *„Închei tura din <peșteră>?”* și explică faptul că ați scanat
intrarea. Apăsați **Închei tura** și tura se încheie; apăsați
**Continuă înregistrarea** — de exemplu când doar treceți prin sala de
la intrare — și intrarea este înregistrată ca punct de tură obișnuit.

O tură oprită **nu** este blocată. Traseul, jurnalul, documentele legate
și orele ei se păstrează, ea intră în istoricul turelor peșterii și o
puteți în continuare redenumi, edita în jurnal, exporta, șterge sau
reporni.

## Pasul 4 — Verificați traseul

Deschideți tura din ecranul **Ture trecute / active** al peșterii sau de
pe cardul din sertar cât timp ea încă rulează. Ecranul se deschide în
vedere listă: un card de rezumat cu peștera, **Început**, **Terminat**,
**Durată** și **Puncte**, apoi fiecare punct în ordinea vizitării, cu o
insignă numerotată, ora și adâncimea locului în dreapta, acolo unde este
cunoscută. Apăsați un rând ca să deschideți acel loc din peșteră.

O tură încă deschisă pe alt telefon — înregistrarea unui coechipier
sosită prin SilexGIS — afișează *„Deschisă — nu se înregistrează pe
acest telefon”* și nu are butoane de oprire sau pauză: acestea
acționează doar asupra turei pe care o înregistrează acest telefon.

Dacă peștera are cel puțin o hartă raster, rândul de butoane oferă și
**Vedere hartă**. Acolo traseul este desenat ca o linie albastră cu
săgeți de direcție și cu un cerc albastru numerotat la fiecare punct și
apar încă trei butoane:

- **Redă traseul** — animează traseul, dezvăluind punctele unul câte
  unul, la aproximativ unul la 0,8 secunde. Apăsați din nou (butonul a
  devenit un stop roșu) ca să săriți la traseul complet.
- **Încadrează traseul** — mărește și deplasează imaginea astfel încât
  tot traseul să încapă pe ecran.
- **Exportă harta** — salvează o imagine a vederii curente prin dialogul
  de salvare al dispozitivului, unde alegeți destinația; mesajul de
  confirmare arată unde a ajuns.

Dacă lipsește o porțiune din traseu, probabil sunteți pe harta greșită:
punctele al căror loc nu are un pin pe harta **selectată** sunt sărite
complet, atât numărul, cât și linia până la ele. Alegeți altă hartă în
banda de deasupra imaginii.

Pe un telefon ținut orizontal, rândul de butoane se reduce doar la
pictograme și derulează lateral — apăsați lung o pictogramă ca să-i
vedeți numele.

<a id="filling-in-what-is-missing"></a>

### Completarea a ceea ce lipsește

Înapoi la suprafață, înregistrarea poate fi completată — în ecranul
turei, fie că tura s-a încheiat, fie că nu:

1. **Cine a fost acolo.** Apăsați **Adaugă participanți și detalii** pe
   cardul rezumat și scrieți numele, separate prin virgulă, plus orice
   altceva merită păstrat, în **Detalii**. **Salvează**.
2. **Puncte din pozele dumneavoastră.** Apăsați **Poze**. Pe Android,
   apăsați **Alege poze** și bifați fotografiile și filmările turei în
   selectorul telefonului; pe iPhone aplicația le găsește singură pe cele
   făcute în zilele turei. Ecranul le listează și citește orice etichete
   QR găsește în ele, completând locul pentru fiecare.
   Pentru celelalte alegeți locul manual (apăsați rândul), debifați ce
   nu trebuie să devină punct, lăsați **Salvează și pozele** activată
   dacă vreți ca pozele să fie atașate locurilor lor și apăsați
   **Adaugă N**. O poză făcută la o intrare poate muta și începutul sau
   sfârșitul turei — aplicația întreabă, cu totul dezactivat până când
   activați dumneavoastră.
3. **Puncte pe care nu le-a înregistrat nimeni.** **Adaugă punct** cere
   locul, apoi ora.
4. **Puncte la ora greșită sau care nu trebuiau să existe.** Meniul
   **⋮** al fiecărui punct are **Schimbă ora** și **Șterge punctul**.
5. **Orele turei înseși.** **⋮ → Ora de început și de sfârșit**.

Dacă nu ați activat **Setări → Jurnalul turei → Regenerează jurnalul
când se modifică punctele**, aceste modificări lasă jurnalul așa cum
era, iar ecranul turei arată apoi **Jurnalul turei nu mai e la zi**;
apăsați acolo **Regenerează** înainte de a exporta un raport —
înlocuiește tot ce ați scris în jurnal. Vedeți
[Ture](../features/trips.md#correcting-the-points) pentru fiecare
opțiune în detaliu.

## Pasul 5 — Jurnalul turei

Jurnalul turei este **scris de aplicație** din evenimentele înregistrate;
nu este un carnet gol. Deschideți tura și apăsați **Jurnal**. Puteți
edita textul liber și apăsați pictograma de salvare ca să-l păstrați.

Ca să schimbați stilul de scriere, apăsați pictograma de carte din bara
de titlu a jurnalului:

| Stil | Cum sună |
|---|---|
| Brut (marcaje de timp + mesaje scurte) | O linie datată pentru fiecare eveniment |
| Clasic (propoziții complete) | Varianta implicită — „S-a ajuns la …” |
| Jurnal de teren (timp scurs + secvență) | „Prima oprire: …”, „S-a continuat spre …” |
| Narativ (paragrafe) | Proză curgătoare; cea mai bună bază pentru un raport |

Schimbarea întreabă **„Regenerăm jurnalul turei?”** și avertizează că
orice modificări manuale se vor pierde — tot jurnalul este reconstruit
din evenimentele înregistrate. Alegerea se memorează pentru întreaga
aplicație și se folosește și la turele viitoare.

Textul scris de dumneavoastră dispare și dacă apăsați **Repornește**,
care reconstruiește jurnalul, și când jurnalul este regenerat după ce ați
modificat punctele. Așa că completați întâi punctele și scrieți în jurnal
la urmă. Punctele noi adăugate cât timp tura rulează sunt *adăugate la
sfârșit* în stilurile Brut, Clasic și Jurnal de teren, așa că nu
deranjează textul deja scris. Narativ își regrupează paragrafele pe
măsură ce sosesc punctele, așa că își rescrie propriul text generat, dar
păstrează ce ați scris după el. Dacă ați reformulat chiar textul
generat, un punct nou lasă jurnalul așa cum l-ați scris și îl marchează
în schimb ca neactualizat.

<a id="step-6--export-a-report"></a>

## Pasul 6 — Exportarea unui raport

1. Deschideți tura și apăsați **Export raport**.
2. Alegeți un șablon în dialogul **Selectează un șablon**. Formatul
   rezultat este cel al șablonului — un șablon ODT produce ODT, un
   șablon DOCX produce DOCX — iar formatul fiecărui șablon este afișat
   sub numele lui. Nu există o alegere de format.
   - Dacă nu aveți încă niciun șablon, aplicația spune *„Nu există
     șabloane. Adăugați un șablon mai întâi.”* și oferă
     **Administrare șabloane**. Același buton se află sub lista de
     șabloane. Ecranul cu șabloane se deschide și din **Setări →
     Jurnalul turei → Administrare șabloane**, și din **Adaugă** în
     dialogul de începere a turei.
   - Dacă jurnalul turei este gol, exportul este refuzat cu *„Nu există
     jurnal de excursie de exportat”*. Deschideți întâi **Jurnal**.
3. Alegeți unde salvați fișierul. Raportul este șablonul cu textul
   jurnalului turei adăugat la sfârșit — harta traseului **nu** este
   inclusă; exportați-o separat cu **Exportă harta**.
4. După salvare, un calculator deschide raportul în aplicația sa
   implicită pentru acel format. Un telefon nu o face: deschideți
   raportul din locul în care l-ați salvat.

Vedeți [Rapoarte de tură](../features/trip-reports.md) pentru șabloane
în detaliu.

## Pasul 7 — Trimiteți datele echipei

Turele, punctele lor, participanții și detaliile lor și legăturile lor
către documente și poze sunt înregistrări obișnuite: ajung la colegii
de echipă printr-o sincronizare sau printr-o arhivă exportată, ca orice
altceva. Șabloanele de raport sunt excepția: ce circulă este intrarea
din lista de șabloane, niciodată fișierul ODT sau DOCX din spatele ei,
așa că fiecare dispozitiv trebuie să-și adauge propria copie. Vedeți
[Partajarea datelor](sharing-data.md).

## Repararea greșelilor după aceea

**Ați oprit tura prea devreme sau ați reintrat în aceeași zi.**
Deschideți tura; acolo unde era butonul roșu de oprire se află acum un
**Repornește** albastru. Mai întâi întreabă *„Repornești această tură?”*
și arată orele de început și de sfârșit care vor fi înlocuite;
**Înlocuiește orele și repornește** continuă. Cât timp se înregistrează
altă tură, repornirea este refuzată cu *„Altă tură se înregistrează:
…”* — opriți-o mai întâi pe aceea. Prin repornire tura devine din nou
tura activă, așa că scanările noi și detectările de beaconuri continuă să
adauge la același traseu. Două consecințe: ora de început este
**resetată la momentul repornirii**, așa că **Început** și **Durată** se
socotesc de acolo, nu de la plecarea inițială —
**⋮ → Ora de început și de sfârșit** o readuce; iar jurnalul este
reconstruit, păstrând punctele anterioare și primind o linie de
„repornire”, dar pierzând tot ce ați scris de mână.

**Un punct lipsește, este greșit plasat sau nu trebuia să existe.**
Vedeți [Completarea a ceea ce lipsește](#filling-in-what-is-missing):
**Adaugă punct**, sau **Schimbă ora** / **Șterge punctul** din meniul
**⋮** al punctului.

**Titlul nu spune nimic.** Deschideți tura și alegeți
**⋮ → Redenumește tura**. Funcționează la fel pentru turele în
desfășurare și pentru cele încheiate și nu atinge nimic altceva, deși
linia de deschidere a jurnalului continuă să citeze titlul vechi până la
regenerarea jurnalului.

**Tura a fost o greșeală.** **⋮ → Șterge tura** întreabă *„Șterge
această tură și toate punctele ei?”*. **Operația nu poate fi anulată**,
iar ștergerea este transmisă colegilor de echipă la următoarea
sincronizare. Dacă tura ștearsă este cea în desfășurare, ea este oprită
întâi, lăsându-vă fără nicio tură activă. Documentele și pozele care
erau legate de ea **nu** sunt șterse — rămân la peștera sau la locul lor
din peșteră și pierd doar legătura cu tura.

**Harta din spatele traseului are nevoie de lucru.** Meniul **⋮** al
ecranului turei conține și **Filtrare locuri peșteră**, **Sortare locuri
peșteră**, **Sortare hărți** și **Administrare hărți**, așa că puteți
adăuga sau corecta o hartă fără să părăsiți tura. Pinurile locurilor nu
pot fi mutate de aici.

## Găsirea turelor anterioare

Odată ce o peșteră are cel puțin o tură **încheiată**, în blocul de
antet al peșterii, sub detaliile ei, apare un buton
**Ture trecute / active (N)**. El deschide ecranul de ture al peșterii:
sus, controalele de pornire / oprire / pauză / vizualizare, apoi tura în
desfășurare dacă există și, mai jos, turele încheiate cu numărul lor de
puncte. Apăsați oricare dintre ele ca să-i revedeți harta, lista de
puncte și jurnalul.

Până când prima dumneavoastră tură dintr-o peșteră nu s-a încheiat,
butonul acela nu există — ajungeți la tura în desfășurare prin cardul din
meniul **⋮** al aplicației.

## Vezi și

- [Ture](../features/trips.md) — fiecare ecran și control în detaliu
- [Rapoarte de tură](../features/trip-reports.md) — șabloane și stiluri de jurnal
- [Navigarea în subteran](navigating-underground.md) — fluxul de scanare
- [Beaconuri BLE](../features/ble-beacons.md) — puncte de tură fără mâini
- [Documente](../features/documents.md) — fotografii, audio și note
- [Partajarea datelor](sharing-data.md) — trimiterea turei către restul echipei
