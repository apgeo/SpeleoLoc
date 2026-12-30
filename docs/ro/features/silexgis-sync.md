# Server de club (SilexGIS)

[← Înapoi la cuprins](../README.md)

SpeleoLoc poate dialoga cu o instalare SilexGIS pe care o ține clubul
dumneavoastră, astfel încât peșterile de pe telefon și peșterile din
registrul clubului să rămână la pas — și, acolo unde instalarea le oferă,
fotografiile, turele și hărțile raster care merg cu ele. Pagina de față
acoperă adăugarea unui server, autentificarea, alegerea a ceea ce poartă
acest dispozitiv, ce circulă și cum, rularea unei sincronizări și citirea
rezultatului.

> **Este ceva nou.** Ecranul este o lucrare recentă și are asperități,
> semnalate acolo unde contează. Nimic altceva din aplicație nu depinde de
> el: dacă nu deschideți niciodată acest ecran, SpeleoLoc se poartă exact ca
> întotdeauna.

## Ce este un server de club și când aveți nevoie de unul

O instalare SilexGIS este un registru de peșteri pe care un club îl ține pe
propriul server, cu interfață web, conturi și permisiuni. Acolo unde un
folder FTP doar păstrează fișiere, un registru păstrează *rânduri*: el știe
cine poate vedea care peșteră, cărui club speologic îi aparține o peșteră și
cine ce a modificat. A sincroniza cu el înseamnă că dispozitivul
dumneavoastră și registrul schimbă între ele peșteri, locuri, ture, hărți și
celelalte unul câte unul, fiecare cu răspunsul lui.

Aveți nevoie de unul doar dacă clubul dumneavoastră are deja o astfel de
instalare. Când nu este configurat nimic, ecranul o spune deschis:

> **Niciun server de club configurat**
> SpeleoLoc funcționează și fără. Adaugă un server doar dacă clubul tău are
> o instalare SilexGIS și vrei ca acest dispozitiv să poarte o parte din
> peșterile ei.

Unele versiuni ale aplicației lasă serverul de club deoparte cu totul —
de exemplu versiunea de testare închisă din magazin. Într-o astfel de
versiune, **Setări** nu are intrarea **Server de club (SilexGIS)** și
niciun alt ecran nu arată ceva din el.

Aceasta este starea obișnuită, nu o defecțiune. Tot ce se află pe
dispozitivul dumneavoastră este al dumneavoastră, fie că există un server,
fie că nu — aplicația nu are niciodată nevoie de unul ca să funcționeze.
Alte ecrane se schimbă doar acolo unde serverul a adus ceva: o secțiune cu
fișierele serverului sub documentele unei peșteri, turele altui telefon în
lista de ture, un speolog de ales pentru un utilizator al telefonului.

**Setări → Server de club (SilexGIS)** este singura cale de intrare. Nu
există niciun buton de server de club în bara paginii principale și niciun
card pentru el în meniul aplicației, așa că o sincronizare are loc
întotdeauna doar pentru că ați deschis acest ecran și ați cerut una. Unele
versiuni ale aplicației sunt construite fără serverul de club; în acestea
intrarea lipsește pur și simplu din **Setări**.

## Ce circulă

Peșterile, zonele de peșteră, locurile din peșteră și ariile de suprafață
circulă întotdeauna, în ambele sensuri, cu numele, descrierile,
coordonatele, adâncimea, codurile de loc, conținutul codurilor QR și
marcajul de intrare ale acestora. O descriere pe care o golești se golește
și pe server. Tot restul circulă doar când instalarea oferă acea parte:

| Ce | În ce sens | Instalarea trebuie să ofere |
|---|---|---|
| Fotografii și documente | În jos la cerere; în sus în timpul unei sincronizări, dacă lăsați fișierele să plece | **Fotografii și documente** ca să le listeze și să le descarce; **Trimiterea fotografiilor și documentelor** ca să le trimită |
| Ture și scanările lor | În ambele sensuri | **Ture** |
| Hărți raster și punctele lor | În ambele sensuri | **Hărți raster**; imaginile lor coboară doar dacă este oferit și **Fotografii și documente** |
| Ce speolog al clubului este un utilizator al telefonului | În ambele sensuri | **Persoane** |
| Deciziile unui verificator despre ce ați trimis | În jos | **Verificare** |
| Modele 3D ale topografiei și locurile puse la stațiile lor | În ambele sensuri | **Modele 3D ale topografiei** — vedeți [Modele 3D de topografie](3d-models.md#cu-silexgis) |

Cardul **Ce oferă serverul** din josul ecranului enumeră aceste părți.
Înainte de prima sincronizare scrie **Nu se știe până la prima
sincronizare.**; după una scrie **La ultima sincronizare, și ce face acest
dispozitiv cu fiecare parte.**, iar fiecare parte spune **Oferit** sau
**Neoferit** și, într-un rând, ce face telefonul cu ea. Cardul păstrează
doar ultimul răspuns: fiecare sincronizare întreabă din nou, iar o
instalare poate opri o parte între două sincronizări. O parte care nu mai
este oferită dispare și de pe celelalte ecrane — lista fișierelor de pe
server, alegerea speologului.

Ce nu circulă niciodată: înregistrările beaconurilor, istoricul
modificărilor, lista participanților unei ture, utilizatorii de pe telefon
(în afară de numele celor care au făcut ceva ce trimiteți — vedeți
[Persoane](#persoane)) și setările dumneavoastră.

### Setările codurilor locurilor

Setările codurilor locurilor nu circulă prin serverul clubului: ele pleacă
în continuare doar cu arhivele și cu sincronizarea FTP. Telefonul citește
setările codurilor locurilor pe care clubul le păstrează pentru peșterile
purtate, dacă păstrează vreunele, și le compară cu ale sale după fiecare
sincronizare.

Când diferă, pe acest ecran și în partea de sus a ambelor file din
**Setări → Identificatori cod loc** apare cardul **Telefonul acesta
codează locurile altfel decât serverul clubului**. El numește fiecare
setare care diferă, cu valoarea de pe server și cu cea de pe telefon;
despre salt-ul de hash spune doar că diferă, fără să-l arate. Nu se
schimbă nimic în locul dumneavoastră: dacă setările clubului sunt cele
corecte, puneți singur aceleași valori, iar cardul dispare de îndată ce
setările coincid. Un server de club care nu păstrează setări pentru
codurile locurilor nu afișează niciun card.

## Ce rută de sincronizare să folosiți

SpeleoLoc are trei moduri de a muta date, iar acestea nu se suprapun prea
mult.

| Rută | Ce circulă | Când o folosiți |
|---|---|---|
| [Sincronizare manuală](sync-and-change-log.md) | Un instantaneu complet al dispozitivului, cu documente și hărți raster incluse, sub forma unui fișier pe care îl duceți de mână | Predați date unei singure persoane, pe stick sau prin e-mail, ori vreți să importați o arhivă cu conflictele arătate |
| [Sincronizare FTP / SFTP](ftp-sync.md) | Aceleași instantanee complete, printr-un folder partajat | O echipă de dispozitive SpeleoLoc se ține singură la pas și nu este implicat niciun registru — un NAS de club, o găzduire web |
| **Server de club (SilexGIS)** | Peșteri, zone de peșteră, locuri și arii de suprafață, rând cu rând; și, acolo unde instalarea le oferă, fotografii și documente, ture, hărți raster, persoane și modele 3D ale topografiei | Registrul clubului este copia de referință, mai multe persoane îl modifică prin interfața lui web, iar telefonul ar trebui să ducă o parte din el pe teren |

Sunt independente și pot fi folosite împreună: o sincronizare cu serverul de
club nu atinge profilurile dumneavoastră FTP și invers. Ce sosește de la
serverul de club nu este înregistrat ca modificări proprii, așa că aducerea
lui nu face de la sine ca dispozitivul să încarce o nouă arhivă FTP. Nici
ce șterge ea aici nu este dus mai departe în arhivele dumneavoastră; vedeți
[Ștergerile circulă](#ștergerile-circulă-și-iau-lucruri-cu-ele).

O excepție de la „instantaneu complet”: un fișier descărcat de pe serverul
de club ca o copie fără locație sau ca o imagine redusă rămâne pe telefonul
care l-a descărcat, la fel și o hartă raster a cărei imagine este o astfel
de copie, cu punctele ei. Arhivele sincronizării manuale și FTP le lasă
deoparte. Alt dispozitiv le primește de la server sau deloc. Vedeți
[Copiile de pe server](#copiile-de-pe-server).

## Adăugarea unui server

Apăsați **Adaugă un server** pe ecranul gol sau creionul de pe cardul
serverului pentru a-l modifica pe cel pe care îl aveți deja. Formularul este
scurt.

| Câmp | Ce puneți în el |
|---|---|
| **Nume** | Etichetă liberă pentru instalare, de exemplu „Clubul Speo Example”. Este numele sub care o arată cardul și mesajul de autentificare. |
| **Adresă** | Adresa web completă a instalării, începând cu `https://` — căsuța este precompletată cu atât. Dacă stă sub un subdirector, păstrați subdirectorul: calea este folosită așa cum este dată. |

O adresă greșită este refuzată când apăsați **Salvează**: căsuța de sub câmp
devine roșie și spune motivul, iar dialogul rămâne deschis până o corectați.

| Ce este greșit | Ce scrie sub căsuță |
|---|---|
| Lipsește gazda, căsuța e goală sau adresa conține un spațiu | **Introdu o adresă completă, de exemplu https://speo.example.org** |
| Nu începe cu `https://` — inclusiv o adresă simplă `http://` | **Adresa trebuie să înceapă cu https://** |
| Conține un nume de utilizator sau o parolă (`https://nume:parola@…`) ori o parte după `?` sau `#` | **Lasă deoparte numele de utilizator, parola și orice parte de după ? sau #** |

O adresă `http://` este refuzată pentru că parola și acreditarea primită de
la server ar traversa rețeaua în clar. O bară oblică de la final este
eliminată la salvare.

În rest se verifică doar *forma*. O adresă bine formată, dar care nu indică
nimic sau indică ceva ce nu este o instalare SilexGIS, este acceptată în
tăcere; aflați abia când încercați să vă autentificați.

Aici nu există buton **Testează conexiunea**, așa cum există pe ecranul FTP.
Autentificarea este primul lucru care contactează efectiv serverul.

**Un profil salvat cu o adresă `http://` de o versiune mai veche** o
păstrează, dar aplicația nu o mai contactează: cardul serverului scrie
**Această adresă nu mai este acceptată. Modific-o astfel încât să înceapă cu
https:// înainte să te autentifici sau să sincronizezi.**, iar o
autentificare sau o sincronizare se oprește cu același sfat. Nimic nu este
trimis la vechea adresă. Corectați-o cu creionul; asta contează ca o
schimbare de server, mai jos.

### Schimbarea adresei

Dacă apăsați creionul și salvați alt server — altă gazdă, alt port,
`http`/`https` sau alt subdirector — aplicația întreabă întâi:

> **Muți profilul pe alt server?**
> Noua adresă poate fi o altă instalare. Se șterg autentificarea salvată,
> selecția aleasă și tot ce ține minte dispozitivul despre discuția cu vechea
> adresă, iar tu va trebui să te autentifici din nou. Peșterile rămân pe
> acest dispozitiv.

**Schimbă adresa** merge mai departe; **Anulează** lasă profilul cum era. Se
șterge ce șterge și [Uită](#uită), mai puțin profilul însuși: numele și
setările pentru fotografii și Wi-Fi rămân, iar **Trimite peșterile explorate
în altă parte** revine la oprit, pentru că ce se publică se decide pentru
fiecare server în parte. Apoi autentificați-vă, alegeți o selecție și
sincronizați; prima rulare se poartă ca prima rulare după ce ați uitat
serverul și l-ați adăugat din nou, așa că citiți nota de la finalul
secțiunii [Uită](#uită) înainte să schimbați adresa unui server pentru care
mai aveți modificări netrimise.

Schimbarea doar a numelui, a literelor mari și mici din adresă sau a barei
de la final nu întreabă nimic și vă păstrează autentificat. Creionul este
inactiv cât timp rulează o sincronizare, la fel ca **Autentificare**,
**Uită**, **Alege** și comutatoarele — vedeți
[Rularea unei sincronizări](#rularea-unei-sincronizări).

Ecranul lucrează cu **un singur** server. Adăugarea unui al doilea nu este
oferită.

## Autentificarea

**Autentificare** de pe cardul serverului cere **E-mail** și **Parolă** —
contul dumneavoastră de pe acea instalare, același pe care îl folosiți în
interfața ei web. Căsuța de e-mail este precompletată cu ultimul cont
folosit.

Parola este folosită pentru autentificare și apoi aruncată. Ce păstrează
dispozitivul este acreditarea returnată de server, iar aceasta ajunge în
seiful securizat al telefonului, niciodată în baza de date — așa că un export
al bazei de date nu o poate duce cu el. După aceea dispozitivul își
reînnoiește singur acreditarea, iar dumneavoastră nu mai sunteți întrebat
până când aceasta expiră.

O autentificare reușită arată un **Autentificat** verde, iar e-mailul
contului apare sub adresă pe cardul serverului. Un eșec arată cu roșu propria
frază a serverului, cuvânt cu cuvânt — aplicația nu inventează un diagnostic,
așa că ce vedeți este ce a spus instalarea.

### Pasul autentificării în doi pași

Dacă pe cont este pornită autentificarea în doi pași, înainte de finalizarea
autentificării apare un dialog **Cod în doi pași**.

- O căsuță **Cod** pentru codul propriu-zis.
- Câte un buton pentru fiecare metodă pe care o poate folosi contul, scriind
  **Trimite un cod prin email**, **Trimite un cod prin sms** și așa mai
  departe — cuvântul este al serverului. Apăsarea unuia cere serverului să îl
  trimită și confirmă cu **Cod trimis**.
- O aplicație de autentificare nu primește niciodată un buton: acel cod se
  află deja în propria dumneavoastră aplicație și nu este nimic de trimis.
  Doar tastați-l.
- Un comutator, **Folosește un cod de recuperare**, oferit întotdeauna.
  Porniți-l și eticheta căsuței devine **Cod de recuperare**; tastați unul
  dintre codurile primite când a fost configurată autentificarea în doi pași.
  Aceasta este calea de întoarcere când telefonul care primește codurile nu
  este cu dumneavoastră.

Apăsați **OK** pentru a încheia. Un cod pe care serverul nu îl acceptă aduce
dialogul înapoi, cu **Codul nu a fost acceptat. Verifică-l și tastează-l din
nou; aplicația de autentificare arată unul nou la fiecare 30 de secunde.**
sub căsuță — tastați-l din nou, sau unul nou, fără să vă întoarceți la
parolă. Anularea dialogului oprește autentificarea; nu se salvează nimic și
puteți relua. După prea multe coduri greșite serverul blochează contul o
vreme, iar dialogul se închide cu propria frază a serverului.

### „Serverul nu a acordat o sesiune de durată”

Uneori autentificarea reușește, iar un mesaj galben spune:

> Serverul nu a acordat o sesiune de durată; s-ar putea să ți se ceară din
> nou parola în curând.

Înseamnă că instalarea a emis o acreditare bună doar pentru următoarele
câteva minute și nimic cu care să o reînnoiască. Sunteți autentificat și
puteți sincroniza acum, dar dispozitivul va avea nevoie din nou de parola
dumneavoastră foarte curând, și iar după aceea. Nimic de pe telefon nu poate
remedia asta — o decid setările de cont ale instalării, așa că este treaba
celui care administrează serverul.

### Când expiră acreditarea

O rulare care găsește acreditarea salvată dincolo de reînnoire se oprește și
scrie **Autentifică-te din nou la *nume*** [Sign in to *name* again]. Nu se
pierde nimic și nu se redescarcă nimic: peșterile dumneavoastră sunt oricum
pe dispozitiv. Schimbarea sau resetarea parolei contului pe server
invalidează acreditarea pe **fiecare** dispozitiv autentificat cu ea, așa că
așteptați-vă să vă autentificați din nou după o schimbare de parolă.

Un server care repornește, este ocupat sau inaccesibil nu vă deconectează.
Rularea se oprește și spune că serverul nu a putut fi contactat sau nu a
putut răspunde acum; acreditarea salvată este păstrată, iar rularea
următoare continuă cu ea. Parola vă este cerută doar atunci când serverul
spune că acreditarea nu mai este valabilă. Dacă răspunsul la o reînnoire se
pierde pe o conexiune slabă, dispozitivul o repetă imediat, cât timp serverul
încă o acceptă.

Din când în când, seiful securizat al unui telefon refuză să salveze o
acreditare nouă. Aplicația mai încearcă o dată; dacă este refuzată din nou,
dispozitivul renunță la autentificare în loc să păstreze una pe care nu o
mai poate reînnoi. O rulare se oprește atunci cu **This device could not
keep the sign-in in its secure storage. Sign in again.** [Dispozitivul nu a
putut păstra autentificarea în spațiul securizat. Autentificați-vă din nou.],
iar o autentificare arată **Autentificarea a reușit, dar spațiul securizat
al dispozitivului nu a păstrat-o. Autentifică-te din nou; dacă se repetă,
repornește dispozitivul.** Nu se pierde nimic altceva.

### Autentificarea cu alt cont

Dacă tastați alt e-mail decât contul afișat pe cardul serverului, aplicația
întreabă întâi:

> **Te autentifici cu alt cont?**
> Dispozitivul este autentificat pe server cu contul *cont*. Dacă te
> autentifici cu alt cont, se șterg selecția aleasă și tot ce ține minte
> dispozitivul despre discuția acelui cont cu serverul, iar tu vei alege din
> nou o selecție. Peșterile rămân pe acest dispozitiv. Dacă *cont* mai are
> modificări de trimis, sincronizează înainte să schimbi contul.

**Schimbă contul** merge mai departe la autentificare; **Anulează** se
oprește înainte să se trimită ceva. Abia după ce noua autentificare reușește,
dispozitivul renunță la selecția contului anterior și la ce șterge
[Uită](#uită), mai puțin serverul însuși: numele, adresa, ce oferă instalarea
și comutatoarele dumneavoastră rămân. Selecția, lista de persoane și
modificările care așteaptă verificarea erau ale contului anterior, iar noul
cont s-ar putea să nu aibă voie să le vadă. Prima sincronizare de după se
poartă ca prima după ce ați uitat serverul și l-ați adăugat din nou, așa că
citiți nota de la finalul secțiunii [Uită](#uită).

Autentificarea din nou cu același cont — chiar și cu e-mailul scris cu alte
litere mari sau mici — nu întreabă nimic și păstrează totul.

## Peșterile purtate de dispozitiv

Un telefon nu poartă întregul registru. Ce poartă este o **selecție** — o
listă cu nume de puncte de pornire de pe server, cu tot ce se află în ele.
Apăsați **Alege** pentru a alege una. Până când o faceți, rândul scrie
**Neales încă**, iar ambele butoane de rulare sunt gri.

Trebuie să fiți autentificat mai întâi; altfel aplicația spune
**Autentifică-te mai întâi pe server** și se oprește.

Selectorul listează selecțiile, fiecare cu numele ei și cu numărul punctelor
ei de pornire, de exemplu *3 rădăcini*. O „rădăcină” este o arie de suprafață
sau o peșteră de la care pornește selecția: vine și tot ce este cuprins în
ea, inclusiv ce se adaugă înăuntru mai târziu, așa că selecția nu are nevoie
de întreținere de fiecare dată când clubul adaugă o galerie.

**Dacă acel cont nu are niciuna**, dialogul o spune:

> Contul nu are încă nicio selecție pe acel server. Creează una din interfața
> web.

Selecțiile se fac pe server, nu în aplicație — acest ecran poate doar să
aleagă dintre cele pe care contul dumneavoastră le are deja. Selecția
altcuiva nu vă este arătată nici dacă îi puteți vedea peșterile.

Selecția hotărăște mai mult decât peșterile: turele, hărțile, fotografiile
și modelele care circulă sunt cele ale peșterilor pe care le poartă.

### Avertismentul despre clubul speologic

O selecție poate exista fără să numească un club speologic. Acestea sunt
marcate în selector cu un triunghi de avertizare, iar alegerea uneia produce:

> Selecția nu numește niciun club, deci tot ce adaugi va fi refuzat. Alege-i
> un club din interfața web.

Citirea funcționează perfect printr-o astfel de selecție. Eșuează tot ce
*trimiteți*: serverul refuză fiecare rând pentru că nu poate spune cărui club
ar trebui să îi aparțină, iar refuzul numește selecția, nu peștera
dumneavoastră, motiv pentru care aplicația vă avertizează în momentul în care
o alegeți, nu după o sincronizare încurcată. Remediul este pe server —
deschideți acea selecție în interfața web și dați-i un club speologic.

### După ce ați ales

Rândul arată apoi **identificatorul** selecției de pe server, nu numele pe
care l-ați ales. Este o asperitate a acestei versiuni; nu este nimic în
neregulă, iar selectorul arată în continuare numele când reintrați în el.

Dacă cineva modifică selecția în interfața web — adaugă o rădăcină, îi
schimbă setările — poziția salvată a dispozitivului rămâne fără sens, iar
următoarea rulare citește singură din nou întreaga selecție. Este normal și
costă doar timp.

## Trimite peșterile explorate în altă parte

Un comutator sub selecție, **oprit implicit**:

> Oprit, se trimit doar peșterile purtate și ce adaugi în ele. Pornit, pleacă
> și o peșteră explorată într-un loc nou - singurul mod de a duce una pe
> server.

Cu el **oprit**, în sus pleacă ce v-a dat deja serverul, plus tot ce ați pus
între timp înăuntru: un loc nou într-o peșteră a clubului, o zonă nouă, o
poziție corectată a intrării. O peșteră pe care ați explorat-o într-un masiv
fără legătură rămâne pe telefon. Este intenționat — configurarea unui server
de club nu ar trebui să vă publice munca proprie, fără legătură cu el.

Cu el **pornit**, se trimite și o peșteră complet nouă (și o arie de
suprafață complet nouă). Acesta este **singurul** mod în care o peșteră
despre care serverul nu a auzit niciodată poate ajunge la el: o selecție
poate porni doar de la ceva ce există deja acolo, așa că o peșteră pe care nu
a încărcat-o nimeni nu poate fi niciodată adăugată într-o selecție.

Porniți-l când contribuiți deliberat cu peșteri noi la registrul clubului și
luați în calcul să îl opriți din nou după aceea.

## Fotografii și documente

### Trimiterea lor și datele mobile

Trei comutatoare pe un card separat, sub selecție. Toate trei sunt
**pornite implicit**.

| Comutator | Ce face |
|---|---|
| **Trimite fotografiile și documentele** | *Oprit, se trimit doar peșterile și locurile; fotografiile și documentele rămân pe acest dispozitiv.* Oprit reține și o hartă raster nouă, a cărei imagine este un fișier. Turele, punctele și modificările hărților aflate deja pe server pleacă în continuare. |
| **Doar prin Wi-Fi** | *Fișierele așteaptă Wi-Fi; tot ce nu are fișier pleacă oricum. Hotspotul unui telefon contează ca Wi-Fi.* Și un cablu contează ca Wi-Fi. |
| **Întreabă înainte de a folosi datele mobile** | Folosit doar cât timp **Doar prin Wi-Fi** este pornit. *Oprit, fișierele doar așteaptă Wi-Fi.* |

Cu toate trei pornite și telefonul departe de Wi-Fi, o sincronizare care are
fișiere de trimis se oprește să întrebe:

> **Trimiți fișierele prin date mobile?**
> 3 fotografii și documente (12.4 MB) sunt gata de trimis, iar acest
> dispozitiv nu este conectat la Wi-Fi.

Apăsați **Trimite acum** sau **Așteaptă Wi-Fi**. Bifați întâi **Ține minte
alegerea** și răspunsul devine o setare: **Trimite acum** ținut minte
oprește **Doar prin Wi-Fi**, **Așteaptă Wi-Fi** ținut minte oprește
**Întreabă înainte de a folosi datele mobile**. Amândouă se văd pe card,
unde le puteți porni la loc. **Așteaptă Wi-Fi** rămâne valabil până la
sfârșitul sincronizării. **Trimite acum** acoperă fișierele numărate în
întrebare: când o sincronizare are de trimis imagini de hărți și apoi
fotografii și documente, fiecare grup este întrebat la rândul lui, cu
numărul și mărimea lui. Un răspuns ținut minte rămâne valabil până la
sfârșitul sincronizării în ambele cazuri. Dacă părăsiți ecranul înainte să
vină întrebarea, fișierele așteaptă.

Imaginile hărților pe care le aduce o sincronizare respectă și ele **Doar
prin Wi-Fi**. Departe de Wi-Fi așteaptă, fără nicio întrebare, iar o
sincronizare prin Wi-Fi le aduce.

Telefonul se ia după ce raportează sistemul. Wi-Fi-ul de la hotspotul unui
telefon este Wi-Fi, iar un Wi-Fi taxat pe megabyte nu este deosebit. Când
sistemul raportează date mobile alături de Wi-Fi sau nu poate spune ce rețea
este — un VPN singur, de exemplu — telefonul o tratează ca date mobile și
întreabă.

Ce așteaptă apare la **Necesită atenția ta** ca **3 fotografii și documente
nu au fost trimise**, cu motivele: așteaptă Wi-Fi, nu mai aveți spațiu pe
server, sunt prea mari, sunt de un tip pe care serverul nu îl acceptă, nu
mai sunt pe acest dispozitiv, nu se potrivesc cu fișierul descris de
înregistrarea lor sau au fost întrerupte (**următoarea sincronizare
continuă**). O peșteră, un loc sau o tură de care atârnă o fotografie care
așteaptă pleacă oricum.

Înainte să plece un fișier, telefonul verifică dacă este chiar fișierul
descris de înregistrarea lui. O înregistrare venită de pe alt telefon ar
putea numi fișierul altui document; un astfel de fișier este reținut, nu
trimis sub alt document. O înregistrare care nu își descrie fișierul se
trimite ca înainte.

### Ce pleacă în sus

Fotografiile, documentele, înregistrările audio și filmele dumneavoastră
pleacă în sus când atârnă de ceva ce serverul deține sau ce trimite aceeași
sincronizare: o peșteră, o zonă, un loc, o tură sau una dintre scanările ei.
După aceea, un titlu sau o descriere modificată pleacă drept modificare, iar
un fișier pe care îl ștergeți aici pleacă drept ștergere.

O fotografie pleacă așa cum este pe telefon, inclusiv locul unde a fost
făcută, dacă fotografia îl înregistrează. Instalarea hotărăște cine poate
vedea locația: un cont care nu are voie primește o copie fără ea.

### Ce coboară

Nimic nu se descarcă de la sine. Lista fotografiilor și documentelor de pe
server coboară odată cu sincronizarea, iar lista de documente a unei
peșteri, a unei zone de peșteră sau a unui loc primește la sfârșit o
secțiune **Pe server**, sub numele instalării, cu fișierele de acolo pe care
telefonul nu le are. Fiecare rând arată felul (**Fotografie**, **Video**,
**Sunet**, **Document**, **Alt fișier**), mărimea acolo unde se știe și
**Ai deja acest fișier** când telefonul are același fișier sub altă intrare
(nu se descarcă din nou) sau **Nu îți este disponibil** când contul
dumneavoastră nu îl poate descărca.

Bifați ce vreți și apăsați **Descarcă (2)**, sau apăsați **Descarcă
fișierele obișnuite** pentru cele pe care cel care îngrijește peștera le-a
marcat ca demne de purtat. O întrebare **Descarcă la** cere apoi o mărime:
**Original, la mărime completă** sau o imagine redusă de **2400 px**,
**1200 px**, **480 px** ori **160 px** în lățime — sunt listate doar
mărimile oferite. **Descarcă fișierele obișnuite** arată cât ar costa
fiecare alegere, de exemplu *8 fișiere, 15.2 MB*; o copie pe care serverul o
face la cerere nu are mărime până nu sosește.

O descărcare merge prin orice rețea are telefonul — comutatoarele de Wi-Fi
privesc trimiterea. La sfârșit, un mesaj numără ce s-a întâmplat: descărcate,
deja pe acest dispozitiv, care nu mai sunt pe server pentru dumneavoastră,
care nu sunt date acestui cont, sau care nu au putut fi descărcate
(**încearcă din nou ca să continui**).

O fotografie sau un document scos de pe o peșteră, un loc sau o tură în
interfața web este scos și de aici, la următoarea sincronizare, iar telefonul
nu îl pune la loc. Un telefon cu care schimbați arhive FTP sau de
sincronizare manuală nu află asta de la al dumneavoastră. Dacă arhiva lui
pune din nou fotografia aici, telefonul nu trimite asta serverului; vedeți
[Ștergerile circulă](#ștergerile-circulă-și-iau-lucruri-cu-ele). O excepție:
un fișier al dumneavoastră își păstrează
ultimul loc pe care stă. Serverul raportează la fel o legătură scoasă și un
fișier șters acolo, iar dacă fișierul a fost șters acolo, următoarea lui
editare îl trimite din nou, împreună cu locul unde stă pe telefonul
dumneavoastră.

Invers, un fișier al dumneavoastră trimis de pe acest telefon este pus și
aici oriunde îl pune interfața web pe o peșteră, o zonă sau un loc pe care
telefonul le are — și atunci când este scos și pus la loc, ceea ce telefonul
poate vedea întâi ca o scoatere. O legătură pe care ați scos-o aici și care
nu a fost încă trimisă rămâne scoasă: scoaterea dumneavoastră pleacă la
următoarea sincronizare.

### Copiile de pe server

Ce primește contul dumneavoastră depinde de regulile instalării, fișier cu
fișier:

- **originalul**, fișierul exact cum este păstrat;
- o copie **fără locație** — întreaga imagine, rescrisă fără locul unde a
  fost făcută; astfel de fișiere poartă în listă eticheta **fără locație**;
- doar **imagini reduse** pe care serverul le desenează la mărimile fixe de
  mai sus.

O copie fără locație și o imagine redusă rămân pe telefonul care le-a
descărcat. Nu sunt trimise niciodată înapoi în sus ca și cum ar fi
originalul, iar arhivele sincronizării manuale și FTP le lasă deoparte,
împreună cu ce atârnă de ele.

## Persoane

Registrul clubului își cunoaște speologii; telefonul își cunoaște
utilizatorii. Când instalarea oferă **Persoane**, puteți spune ce speolog
este un utilizator al telefonului.

Deschideți **Setări → Utilizatori** și apăsați pe un utilizator. Dialogul
**Editează utilizator** se încheie atunci cu **Speolog pe Clubul Speo
Example** — numele instalării — cu lista speologilor clubului; cel căruia îi
aparține contul dumneavoastră este marcat *Invented Caver (tu)*. Alegeți
unul. Sub căsuță aplicația scrie **Se trimite la următoarea sincronizare**
până când a plecat, sau **Ales pe server** când legătura a fost făcută în
interfața web.

- Căsuța apare doar pentru un utilizator care există deja — salvați întâi
  unul nou — și doar după ce o sincronizare a adus lista speologilor
  clubului.
- Alegerea nu poate fi ștearsă de pe telefon, doar înlocuită cu alt speolog.
  O legătură se desface în interfața web.
- Ce pleacă în sus despre un utilizator al telefonului este numele de
  utilizator, prenumele și numele, și doar pentru utilizatorii care au
  făcut ceva ce trimite sincronizarea sau pentru care ați ales un speolog.
  Câmpul **Detalii** nu circulă niciodată.

## Ture

Când instalarea oferă **Ture**, turele dumneavoastră din peșterile purtate
pleacă în sus cu scanările lor: titlul, detaliile, jurnalul turei, începutul
și sfârșitul, iar pentru fiecare scanare locul, ora și notițele.
Fotografiile și documentele făcute în timpul turei pleacă odată cu ele când
**Trimite fotografiile și documentele** permite. Lista participanților nu
circulă.

Turele înregistrate pe alte telefoane coboară și ele, dar sunt ținute
deoparte. În lista **Ture trecute / active** a unei peșteri, un comutator
scrie **Arată turele de pe Clubul Speo Example**, cu **2 de pe Clubul Speo
Example ascunse** sub el. Porniți-l ca să le listați. Fiecare poartă atunci
o mică insignă cu un nor (**Înregistrată pe alt telefon, citită de pe
Clubul Speo Example**), iar rândul de sub titlu scrie **înregistrată de
Invented Caver** când lista speologilor clubului numește cine a înregistrat-o.
O tură a altui telefon care încă rulează acolo apare cu **încă deschisă**.
Comutatorul este din nou oprit de fiecare dată când deschideți lista.

Când deschizi o astfel de tură, o scanare făcută de alt speolog decât cel
care a înregistrat tura scrie **scanată de Second Invented** după ora ei,
când lista speologilor clubului îl numește. Scanările speologului care a
înregistrat tura nu scriu nimic în plus, ca același nume să nu se repete
pe fiecare rând.

O tură care sosește cu numele uneia aflate deja pe telefon, sau o scanare
a aceluiași loc în același moment, nu este salvată; cea de aici se păstrează,
iar **Necesită atenția ta** scrie **2 ture sau scanări nu au fost salvate**.

## Hărți raster

Când instalarea oferă **Hărți raster**, hărțile peșterilor purtate coboară
cu punctele lor, iar ale dumneavoastră pleacă în sus la fel. Punctele
adăugate, mutate sau șterse în interfața web sosesc la următoarea
sincronizare ca orice altă modificare — cu excepția unui punct pe care
l-ați modificat aici și nu l-ați trimis încă, care rămâne cum l-ați lăsat.

O hartă nouă pleacă în sus doar cât timp **Trimite fotografiile și
documentele** este pornit, pentru că imaginea ei este un fișier; altfel
așteaptă, cu punctele ei.

Imaginea unei hărți coboară în timpul sincronizării, prin orice rețea, și
doar dacă instalarea oferă și **Fotografii și documente**. Este originalul
acolo unde contul dumneavoastră îl primește, altfel copia fără locație,
altfel cea mai mare imagine redusă pe care o desenează serverul. Pe o
imagine redusă aplicația scalează punctele ca să se potrivească, iar o notă
deasupra hărții spune ce puteți face:

- **Aceasta este o imagine redusă de pe server. Punctele sunt afișate pe ea,
  dar nu pot fi plasate sau mutate.**
- **Aceasta este o imagine redusă de pe server. Punctele nu pot fi afișate
  sau plasate pe ea; punctele rămân salvate.** — când aplicația nu poate
  spune unde merg, de exemplu la o imagine păstrată culcată pe o parte.

Când imaginea unei hărți este rotită sau oglindită în interfața web,
imaginea redusă este descărcată din nou, dacă nu ați modificat harta aici
între timp.

O hartă care coboară cu numele și tipul unei hărți a aceleiași peșteri
aflate deja pe telefon este salvată cu un număr după nume, de exemplu
**Plan (2)**, iar punctele ei vin odată cu ea. O puteți redenumi; dacă
modificați harta aici, următoarea sincronizare trimite numele pe care îl
are pe telefon.

La **Necesită atenția ta**, **2 hărți raster sau puncte de pe hărți nu au
fost salvate** înseamnă că pe telefon exista deja o hartă cu același fișier
de imagine, sau un punct al aceluiași loc pe aceeași hartă, și a fost
păstrată. **2 imagini
de hartă nu au fost descărcate** înseamnă că acele hărți sunt aici fără
imagine; următoarea sincronizare încearcă din nou.

## Modele 3D ale topografiei

Când instalarea oferă **Modele 3D ale topografiei**, circulă și modelele
clubului pentru peșterile purtate, împreună cu locurile puse la stațiile
lor. Au pagina lor: [Modele 3D de topografie — Cu
SilexGIS](3d-models.md#cu-silexgis).

Modelele aduc și poziția lor topografiată, pentru vederea terenului 3D.
Pentru modelele aflate pe server dinainte ca acesta să o poată trimite, un
administrator rulează acolo o singură dată, după actualizare,
**Administrare → Întreținere → Datele topografiilor**. Vedeți
[Unde este desenată peștera](3d-terrain.md#unde-este-desenată-peștera).

În versiunile care au această vedere, serverul poate oferi și relieful pentru
ea, dacă clubul l-a pregătit. El nu face parte din sincronizare: îl descărcați
în aplicație, pătrat cu pătrat. Vedeți
[De unde vine relieful](3d-terrain.md#de-unde-vine-relieful).

## Rularea unei sincronizări

Două butoane pe cardul **Sincronizare**, ambele dezactivate până când este
aleasă o selecție și cât timp o rulare este în curs (lângă titlu apare un mic
indicator rotativ):

| Buton | Ce face |
|---|---|
| **Sincronizează acum** | Rularea obișnuită. Trimite ce s-a schimbat aici, apoi citește ce s-a schimbat pe server de la ultima citire a acestui dispozitiv. |
| **Citește tot** | Aceeași rulare, doar că jumătatea de citire pornește fiecare parte de la început, nu de unde a rămas. |

Cât timp o rulare este în curs, restul ecranului o așteaptă și el:
creionul, **Autentificare**, **Uită**, **Alege** și comutatoarele sunt
inactive până la sfârșitul rulării, iar între timp fiecare card scrie sub
ele *Disponibil după ce se termină sincronizarea*. Rularea continuă cu serverul,
autentificarea și setările cu care a pornit, așa că o schimbare făcută la
jumătate ar fi anulată de ea sau ar lăsa-o să scrie sub un server pe care
tocmai l-ați uitat.

Ambele **trimit întâi și citesc apoi**, intenționat: altfel, o peșteră pe
care ați șters-o aici v-ar fi înapoiată direct de citirea care ar rula
înaintea trimiterii.

Când o sincronizare este întreruptă după trimitere — conexiunea cade înainte
să sosească răspunsul serverului — următoarea sincronizare trimite întâi din
nou aceleași peșteri și locuri, în aceeași cerere. Serverul o recunoaște și
răspunde ce a hotărât prima dată, așa că propriile modificări nu vi se
întorc ca **S-a schimbat și pe server**.

Folosiți **Citește tot** când lipsește ceva la care vă așteptați — mai ales
după ce cineva acordă contului dumneavoastră acces la o peșteră. Primirea
permisiunii nu schimbă peștera în sine, așa că o rulare obișnuită nu are
motiv să o observe și nu o va observa niciodată; o citire completă este cea
care o aduce. Este întotdeauna sigură, doar mai lentă.

### Citirea rezultatului

Când rularea se încheie, cardul arată o frază și, sub ea, un mic rând de
numere:

> 3 primite, 2 trimise, 1 șterse

- **primite** — rânduri scrise în baza dumneavoastră de date, fie nou
  adăugate, fie actualizate din versiunea serverului: peșteri, locuri, ture,
  scanări, hărți, puncte, modele.
- **trimise** — rânduri pe care serverul le-a luat de la dumneavoastră.
- **șterse** — rânduri șterse aici pentru că au fost șterse pe server.

Când încărcările unui cont așteaptă un verificator, fraza adaugă câte
așteaptă (*2 așteaptă verificarea* [2 waiting for review]). Când nu este
nimic de făcut în niciun sens, fraza scrie **La același nivel cu serverul**
[Already level with the server]. O parte pe care instalarea a oprit-o în
timpul rulării este numită la sfârșit — *Serverul nu oferă înregistrările
turelor în acest moment.* [The server does not offer the trip recordings at
the moment.] — iar restul rulării a mers mai departe. O rulare eșuată arată motivul cu
roșu, în cuvintele serverului acolo unde există unele.

Nu există bară de progres, nici detaliu pe fișier și nicio filă de jurnal
cum există pe ecranul FTP; o rulare fie se încheie cu numere, fie eșuează cu
o frază.

### Ștergerile circulă și iau lucruri cu ele

Aceasta este partea distructivă, în ambele sensuri.

- O peșteră sau un loc **șters pe server** este șters și aici la următoarea
  citire, împreună cu ce conține și cu ce atârnă de el pe acest dispozitiv —
  locurile și zonele lui, legăturile cu hărțile, punctele de tură,
  legăturile către documente și înregistrările beaconurilor. Nu ajunge
  într-un coș; a dispărut. Turele, hărțile și punctele șterse pe server
  pleacă la fel; fișierul imagine al unei hărți șterse pleacă și el, afară
  de cazul în care altă hartă de aici arată aceeași imagine.
- În afară de cazul în care conține muncă de-a dumneavoastră pe care
  serverul nu a avut-o niciodată: o modificare încă netrimisă sau care
  așteaptă un verificator, un loc ridicat aici și netrimis, o tură sau o
  hartă neîncărcată, înregistrarea unui beacon. Atunci nu se șterge nimic.
  Peștera sau locul rămâne așa cum este, nu este trimis și ajunge pe pagina
  **Necesită o decizie** ca **Ștearsă pe server, dar conține lucru de-al tău
  pe care serverul nu l-a avut**; vedeți [Pagina Necesită o
  decizie](#pagina-necesită-o-decizie). Acolo o puteți șterge și de aici,
  o puteți păstra pe telefon sau o puteți trimite din nou la server ca
  element nou. Serverul păstrează pentru totdeauna identitatea unui element
  șters, așa că o peșteră trimisă din nou pleacă sub identificatori noi, cu
  fiecare zonă și loc din ea, iar turele, hărțile, fotografiile și
  documentele ei sunt mutate pe ea pe telefon. Serverul vede elemente noi;
  deocamdată nimic de pe el nu spune că au fost șterse acolo înainte.
- Ce șterge serverul se șterge doar de pe acest telefon. Nu este scris în
  [istoricul modificărilor](sync-and-change-log.md#istoric-modificări) și nu
  circulă în arhivele FTP sau de sincronizare manuală, așa că un telefon cu
  care schimbați arhive își păstrează copia până se sincronizează el însuși
  cu serverul sau până ștergeți chiar dumneavoastră elementul.
- Următoarea arhivă a acelui telefon vă poate aduce elementul înapoi. Atunci
  rămâne pe telefonul dumneavoastră și **nu este trimis serverului care l-a
  șters**, și nici ceva din el sau de pe el: zone și locuri, ture, scanări,
  hărți raster și punctele lor, locuri la stații 3D, fotografii și
  documente. La fel este și cu o fotografie sau un document scos pe server
  de pe o peșteră, un loc sau o tură. Elementul apare pe pagina **Necesită o
  decizie** ca **Ștearsă pe server; a readus-o o arhivă de sincronizare**,
  marcat **Păstrată doar pe acest dispozitiv**. Dacă îl modificați, tot nu
  este trimis. **Trimite din nou ca nou** îl trimite, cu tot ce conține;
  **Șterge** îl elimină de aici și, prin următoarea dumneavoastră arhivă, de
  pe telefoanele cu care schimbați arhive. Dacă nu alegeți nimic, nu se
  întâmplă nimic.
- Lucrul acesta se ține minte pentru fiecare server în parte: un element
  șters de un server poate pleca în continuare la altul. Dacă serverul pune
  elementul la loc, acesta se sincronizează din nou ca înainte; dacă între
  timp a fost modificat pe telefonul dumneavoastră, sunteți întrebat care
  versiune rămâne. Sunt cunoscute doar ștergerile citite de acest telefon,
  iar **Uită** le șterge odată cu restul.
- O tură sau o hartă raster pe care serverul o șterge singură, cât timp
  peștera ei rămâne, nu intră aici. Dacă o arhivă o readuce, telefonul o
  trimite, iar serverul o refuză.
- O peșteră sau un loc **pe care îl ștergeți aici**, dacă serverul îl
  cunoștea deja, este trimis ca ștergere la următoarea rulare, iar serverul îl
  elimină *cu tot ce se află în el*. Turele și hărțile raster pleacă la fel,
  chiar și una venită de pe alt telefon: serverul o elimină pentru toți, iar
  telefonul care a făcut-o își șterge propria copie la următoarea
  sincronizare. Ștergerea unei peșteri, a unui loc, a unei ture sau a unei
  hărți raster pe care serverul o are spune asta în confirmare: *Și Clubul
  Speo Example are acest element. Următoarea sincronizare îl șterge și acolo,
  pentru toți cei care îl citesc, inclusiv pentru cel care l-a făcut.*
  Ștergerea mai multor peșteri sau locuri deodată le numără pe cele pe care
  serverul le are: *Și Clubul Speo Example are 2 dintre ele. …*

Niciuna nu cere confirmare în momentul sincronizării. Confirmarea a fost
însăși ștergerea. Dacă nu sunteți sigur, faceți o copie de siguranță înainte
de a sincroniza — vedeți [Export, import și copie de siguranță a bazei de
date](database-export-import.md).

## Peșteri protejate

Serverul poate marca o peșteră, o zonă sau un singur loc ca protejat,
adică locația exactă este restricționată. Aplicația păstrează acest marcaj
și arată **Locație protejată** sub numele peșterii, pe pagina ei. O
peșteră este socotită protejată când ea, zona ei de suprafață sau ceva din
interiorul ei este protejat.

Marcajul vine odată cu peștera la fiecare sincronizare și se schimbă când
serverul trimite peștera cu alt marcaj. Nu îl puteți pune de pe telefon,
iar telefonul nu îl trimite niciodată înapoi. Dacă un al doilea server
protejează aceeași peșteră, este de ajuns unul dintre ele.

Peșterile protejate rămân complete pe telefon. Aplicația vă avertizează
înainte ca una să plece de pe el într-un export, într-o sincronizare FTP
sau într-o sincronizare cu alt server de club, iar dumneavoastră hotărâți:

- un export întreabă de fiecare dată, vedeți
  [Când conține peșteri protejate](database-export-import.md#când-conține-peșteri-protejate);
- sincronizarea FTP întreabă o dată pentru fiecare server, vedeți
  [Peșterile protejate sunt întrebate](ftp-sync.md#peșterile-protejate-sunt-întrebate);
- sincronizarea cu alt server de club întreabă o dată pentru fiecare server,
  vedeți [mai jos](#trimiterea-unei-peșteri-protejate-pe-alt-server-de-club).

În versiunile care au vederea **Teren 3D**, o hartă online nu se așază peste
o peșteră protejată până nu o cereți acolo, pentru că autorul hărții vede ce
loc este privit. Este valabil până părăsiți vederea. Vedeți
[Teren 3D](3d-terrain.md#peșteri-protejate).

Marcajul merge împreună cu arhivele de sincronizare și cu exporturile de
date, așa că și telefonul care primește peștera de la al dumneavoastră
avertizează, dacă aplicația de pe el cunoaște marcajul.

### Trimiterea unei peșteri protejate pe alt server de club

Dacă sincronizați cu două servere de club, o peșteră protejată de unul ar
ajunge și pe celălalt. Prima dată când urmează să se întâmple acest lucru,
sincronizarea se oprește și numește peșterile:

- **Trimite oricum** — peșterile se trimit ca oricare altele.
- **Nu trimite** — ele rămân pe telefon cu tot ce conțin: zone, locuri,
  ture, hărți raster și orice document nou legat de ele. Restul se
  sincronizează.

Răspunsul se păstrează pentru acel server. Îl vedeți în cardul serverului,
pe pagina **Server de club**, unde **Schimbă** vă întreabă din nou. Dacă
închideți întrebarea fără să răspundeți sau nu este nimeni care să răspundă,
peșterile rămân pe telefon la acea sincronizare, cardul **Necesită atenția
ta** o spune, iar următoarea sincronizare întreabă din nou.

Întrebarea este despre locațiile pe care serverul nu le are încă. Dacă are
deja peștera, întreabă doar despre locurile noi care au poziție. Ce a primit
mai demult rămâne acolo: dacă alegeți mai târziu **Nu trimite**, nimic nu
se retrage.

### Despre ce nu avertizează aplicația

- **O peșteră a cărei poziție exactă nu o mai puteți vedea.** Serverul pur
  și simplu nu mai trimite acea peșteră contului dumneavoastră. Telefonul
  nu află de ce. Peștera rămâne cum era, iar dacă nu avea marcaj, aplicația
  nu avertizează.
- **Serverul care protejează peștera.** El are deja peștera, așa că
  sincronizarea cu el nu întreabă.
- **Modificările la ce are deja un alt server de club.** Dacă are peștera
  sau locul, modificările ulterioare ajung acolo fără întrebare, chiar și
  când adăugați o poziție unui loc pe care îl are fără poziție.
- **Arhivele trimise mai demult.** Ele rămân pe serverul FTP și după ce
  alegeți **Doar primește**. Ștergeți-le de acolo dacă nu trebuie citite.

### Când încă nu se știe care peșteri sunt protejate

După actualizarea de la o versiune fără acest marcaj, sincronizați o dată
cu serverul clubului. Acea sincronizare recitește toate peșterile și
completează marcajele. Dacă este întreruptă, următoarea continuă de acolo.

Până se încheie, fiecare export spune că încă nu se știe care peșteri sunt
protejate, iar sincronizarea FTP întreabă de fiecare dată înainte să
trimită. La fel face o sincronizare care ar trimite peșteri noi pe alt
server de club; cu **Nu acum** toate rămân pe telefon până la următoarea
sincronizare. Puteți continua oricum.

Dacă acel server nu mai există sau nu mai sincronizați cu el, bifați **Nu
mai sincronizez cu acel server. Nu mai aminti acest lucru.** înainte să
continuați. De atunci aplicația întreabă doar despre peșterile pe care le
știe deja ca protejate.

Un telefon fără peșteri de pe un server de club nu vede niciodată acest
lucru. Nici unul care uitase serverul înainte de actualizare: nimic de pe
el nu mai spune ce peșteri au venit de acolo.

## Necesită atenția ta

Când o rulare lasă ceva de decis sau de știut pentru dumneavoastră, sub
cardul de sincronizare apare un card **Necesită atenția ta**. Rămâne acolo
cât timp aplicația rulează, inclusiv dacă părăsiți ecranul și reveniți, dar
cardul în sine nu este consemnat: închiderea aplicației îl pierde. Ce
așteaptă un verificator sau decizia dumneavoastră *este* consemnat, iar
următoarea rulare îl numără din nou; refuzurile și rapoartele de apropiere
nu sunt, iar următoarea rulare scoate la suprafață doar ce este încă
nerezolvat.

Intrările pe care le poate avea:

- **2 așteaptă decizia ta** — deschide pagina **Necesită o decizie**;
  vedeți [Verificări și decizii](#verificări-și-decizii).
- **2 așteaptă verificarea** — vedeți
  [Verificări și decizii](#verificări-și-decizii).
- **3 fotografii și documente nu au fost trimise** — vedeți
  [Trimiterea lor și datele mobile](#trimiterea-lor-și-datele-mobile).
- **2 peșteri protejate nu au fost trimise** — vedeți
  [Trimiterea unei peșteri protejate pe alt server de club](#trimiterea-unei-peșteri-protejate-pe-alt-server-de-club).
- **S-a schimbat și pe server**, **Refuzat**, **Exista deja ceva în
  apropiere** și **rânduri care nu au putut fi salvate**, mai jos.
- Ture, hărți și imagini de hartă nesalvate sau nedescărcate — vedeți
  [Ture](#ture) și [Hărți raster](#hărți-raster).

### S-a schimbat și pe server

Cineva a modificat aceeași peșteră sau același loc după ultima citire a
acestui dispozitiv, așa că versiunea dumneavoastră **nu** a fost aplicată —
nu s-a pierdut nimic din ce este al dumneavoastră și nu s-a suprascris nimic
din ce este al lor. Intrarea poartă formularea proprie a serverului, iar apoi
fie:

- **Pe server: *nume*** — versiunea serverului pentru acel rând, ca să vedeți
  cu ce aveți de-a face; fie
- **Citește tot ca să vezi versiunea de pe server.** — serverul nu a returnat
  versiunea lui, pentru că este posibil ca acel cont să nu aibă poziția acelei
  peșteri.

Rândul ajunge totodată pe pagina **Necesită o decizie** și nu este trimis
din nou până nu alegeți acolo: înapoi la versiunea serverului, sau o
păstrați pe a dumneavoastră. La fel se întâmplă cu o tură, o hartă, o
fotografie sau un punct care a întâlnit o versiune mai nouă pe server.

În această versiune nu există o vedere de îmbinare, dar înainte să vă
întoarceți la versiunea serverului pe pagina **Necesită o decizie**,
întrebarea arată ce diferă, sub **Ce se schimbă pe acest telefon**: fiecare
câmp în care cele două versiuni nu se potrivesc — nume, descriere, poziție,
altitudine, adâncime, codurile locului și QR, și câmpurile unei ture, ale
unei scanări, ale unei hărți, ale unui punct pe hartă sau ale unei
fotografii — cu **Pe acest telefon** și **Pe server** sub el. Câmpurile care
se potrivesc nu sunt arătate. Când telefonul nu a primit versiunea
serverului, scrie *Versiunea serverului nu a fost trimisă; compară în
interfața web.* Ca să ajungeți la un amestec al celor două, luați versiunea
serverului și apoi modificați-o aici.

### Refuzat

Serverul nu a acceptat un rând. Titlul este propriul cod de motiv al
serverului acolo unde a numit unul — un șir tehnic precum
`access.create_forbidden` — altfel doar **Refuzat**, iar sub el fraza
serverului plus un rând care spune ce duce lucrurile mai departe:

| Rând | Ce aveți de făcut |
|---|---|
| **Încearcă din nou mai târziu.** | O problemă trecătoare — serverul era ocupat sau inaccesibil. Sincronizați din nou peste o vreme. |
| **Autentifică-te din nou.** | Acreditarea a expirat în timpul rulării. Apăsați **Autentificare** și rulați din nou. |
| **Se va trimite din nou la următoarea sincronizare.** | Nimic de făcut; dispozitivul a păstrat rândul și îl va reîncerca. |
| **Cineva trebuie să schimbe ceva pe server.** | Aplicația nu poate remedia. De obicei o permisiune, un club speologic lipsă la selecție sau un tip de peșteră pe care instalarea nu îl cunoaște. Citiți fraza serverului și duceți-o celui care administrează instalarea. |
| **Acesta nu poate fi trimis așa cum este.** | Contul dumneavoastră nu are voie să scrie acel rând sau să îl scrie acolo — ori rândul are nevoie de o schimbare pe care doar dumneavoastră o puteți face, cum ar fi elementul sub care stă sau forma lui. Restul rulării nu a fost afectat, iar rândul rămâne în siguranță pe dispozitiv. |

Un refuz este pe rând. Patruzeci de peșteri modificate în subteran și una
refuzată înseamnă că treizeci și nouă au plecat în sus.

O peșteră, o zonă sau un loc refuzat cu **Acesta nu poate fi trimis așa cum
este.**, ori refuzat pentru că serverul îi folosește deja identificatorul sau
nu îi cunoaște tipul, ajunge și pe pagina **Necesită o decizie** ca **Nu a putut fi
salvat** și nu se mai trimite până nu îl modificați sau nu alegeți acolo. Unul
refuzat pentru că peștera sau zona în care se află nu era pe server pleacă din
nou de la sine, la sincronizarea de după ce peștera sau zona ajunge acolo. O
modificare a unui rând pe care serverul se dovedește că nu îl are pleacă în
sus ca rând nou la următoarea sincronizare. O modificare a unui rând pe care
serverul l-a șters între timp este păstrată aici și pusă pe acea pagină ca
**Ștearsă pe server, dar conține lucru de-al tău pe care serverul nu l-a
avut**. O ștergere pe care contul dumneavoastră nu are voie să o facă este
abandonată, iar rândul de pe server revine la aceeași sincronizare.

### Exista deja ceva în apropiere

Nu este nicidecum un refuz — intrarea o spune:

> Rândul tău a fost salvat. Dacă e aceeași peșteră rămâne decizia ta.

Serverul a observat că peștera sau intrarea pe care tocmai ați **creat-o**
stă aproape de ceva ce deține deja și enumeră ce anume, fiecare cu numele lui
și cu cât de departe este (**la 120 m**). Atingeți intrarea pentru a desfășura
lista. Erați offline când ați decis să o adăugați și nu ați putut întreba,
așa că serverul vă spune după aceea.

Ce aveți de făcut: uitați-vă la vecini în interfața web. Dacă sunt aceeași
peșteră, îmbinați-i acolo — aplicația nu o poate face pentru dumneavoastră.
Dacă sunt cu adevărat diferiți, ignorați intrarea.

Două lucruri de știut înainte de a vă încrede în ea. Se caută doar printre
rândurile pe care serverul le-ar putea arăta contului dumneavoastră, iar o
instalare poate opri complet verificarea fără să spună — așa că un raport gol
nu este dovadă că nu există nimic în apropiere.

### Rânduri care nu au putut fi salvate

> *N* rânduri nu au putut fi salvate
> Se află într-o peșteră pe care contul nu o poate vedea.

Serverul v-a trimis un loc sau o zonă, dar nu și peștera căreia îi aparține,
pentru că este posibil ca acel cont să nu poată citi acea peșteră. Un loc
fără peșteră nu este ceva ce SpeleoLoc poate păstra, așa că acele rânduri au
fost aduse și abandonate, în loc să fie salvate pe jumătate. Datele
dumneavoastră nu au nimic în neregulă.

Serverul poate trimite un loc cu o pagină sau mai multe înaintea peșterii
lui. O sincronizare întreruptă între ele — o conexiune pierdută, aplicația
închisă — păstrează un astfel de rând și îl salvează când peștera sosește la
o sincronizare ulterioară; doar o sincronizare care citește până la capăt
numără aici ce încă așteaptă.

Dacă ar trebui să aveți acces la acea peșteră, cereți-l pe server, apoi
reveniți și apăsați **Citește tot** — o rulare obișnuită nu îl va prelua.

## Verificări și decizii

### Când încărcările așteaptă un verificator

O instalare poate marca un cont astfel încât încărcările lui să fie
verificate. Ce trimite acel cont este atunci reținut de server pentru un
verificator, în loc să fie scris. Telefonul numără asta la **Necesită
atenția ta**:

> **2 așteaptă verificarea**
> Ce trimite acest cont este verificat de cineva înainte să fie salvat pe
> server. Până atunci vezi în continuare versiunea ta.

O modificare reținută nu este trimisă din nou cât timp așteaptă. Modificați-o
din nou și noua versiune pleacă în sus și așteaptă în locul ei.

Când instalarea oferă **Verificare**, fiecare sincronizare citește la
sfârșit deciziile verificatorilor. O modificare acceptată devine a
serverului și nu vi se mai cere nimic; când verificatorul a acceptat doar o
parte din ea, versiunea serverului o înlocuiește pe a dumneavoastră aici. O
modificare respinsă, sau acceptată dar care nu a putut fi scrisă, ajunge pe
pagina **Necesită o decizie**.

### Pagina Necesită o decizie

Se ajunge la ea din **2 așteaptă decizia ta** de pe cardul **Necesită
atenția ta**:

> Respinse de un verificator, modificate și pe server sau șterse acolo.
> Alege ce faci cu fiecare.

Fiecare element își arată numele (sau **(fără nume)**), ce este —
**Peșteră, zonă sau loc**, **Utilizator al telefonului**, **Fotografie sau
document**, **Unde este atașată o fotografie sau un document**,
**Înregistrare de tură**, **Scanare din tură**, **Hartă raster**, **Punct pe
o hartă raster**, **Loc la o stație a unui model 3D** — și de ce se află
acolo:

- **Respins** — un verificator a spus nu, cu nota lui dedesubt când a scris
  una;
- **Nu a putut fi salvat** — refuzat când serverul l-a scris, cu codul
  serverului: pe loc sau după ce un verificator l-a acceptat; adesea contului
  îi lipsește un drept sau l-a pierdut;
- **S-a schimbat și pe server** — vedeți mai sus;
- **Ștearsă pe server, dar conține lucru de-al tău pe care serverul nu l-a
  avut** — vedeți [Ștergerile circulă](#ștergerile-circulă-și-iau-lucruri-cu-ele);
- **Ștearsă pe server; a readus-o o arhivă de sincronizare** — vedeți
  [Ștergerile circulă](#ștergerile-circulă-și-iau-lucruri-cu-ele). Nu
  întreabă nimic: apare aici ca să o puteți trimite sau șterge;
- **Alt punct marchează acest loc pe harta de pe server** — punctul
  dumneavoastră și unul aflat deja pe server stau pentru același loc;
  perechea lui la modelele 3D este **Serverul pune deja acest loc la altă
  stație a acestui model**.

**Ștergerea ta** marchează o ștergere de-a dumneavoastră, iar **Nou aici;
serverul nu l-a avut niciodată** ceva ce există doar pe telefon. Butoanele,
după caz:

| Buton | Ce se întâmplă |
|---|---|
| **Folosește versiunea serverului** | Întreabă întâi, în afară de cazul în care elementul este o ștergere de-a dumneavoastră: **Folosești versiunea serverului?** — *Versiunea ta de pe acest dispozitiv este înlocuită cu cea a serverului. Modificările tale se pierd.* Întrebarea arată câmpurile care diferă, telefon față de server (vedeți [S-a schimbat și pe server](#s-a-schimbat-și-pe-server)). Apoi versiunea dumneavoastră este înlocuită cu a serverului: **Versiunea serverului a fost pusă la loc.** Când telefonul nu a primit versiunea serverului, butonul scrie **Recitește de pe server**, iar răspunsul este **Versiunea serverului vine la următoarea sincronizare.** |
| **Păstrează-o pe a mea, nu o trimite** | **Păstrată pe acest dispozitiv. Se trimite din nou când o modifici.** Pentru ceva șters pe server întreabă întâi: **O păstrezi pe acest dispozitiv?** — *Clubul Speo Example nu o mai are. Rămâne pe acest dispozitiv și nu se trimite. Dacă o modifici pe ea sau ceva din ea, următoarea sincronizare o trimite din nou la Clubul Speo Example ca element nou, cu tot ce conține.* Apoi: **Păstrată doar pe acest dispozitiv. Dacă o modifici, pleacă din nou la server ca element nou.** Rămâne pe această pagină marcată **Păstrată doar pe acest dispozitiv**, iar cardul **Necesită atenția ta** o numără ca **1 păstrate doar pe acest dispozitiv**, ca să o puteți încă trimite din nou sau șterge. |
| **Trimite din nou ca nou** | Pentru ceva șters pe server: păstrat, încă nehotărât sau readus de o arhivă. Întreabă întâi: **O trimiți din nou ca element nou?** — *Clubul Speo Example a șters-o. Următoarea sincronizare o trimite acolo din nou ca element nou, cu tot ce conține. Pe acest dispozitiv primește identificatori noi, așa că nu mai contează ca elementul care a fost șters.* Apoi: **Pleacă la server ca element nou la următoarea sincronizare.** Pleacă chiar și când **Trimite peșterile explorate în altă parte** este oprit; o peșteră trimisă astfel nu este în selecția dumneavoastră de pe server până nu o adaugă cineva acolo. Pentru o fotografie sau un document atașat din nou de o arhivă se trimite doar locul unde este atașat: *Clubul Speo Example a scos fotografia sau documentul din acel loc. Următoarea sincronizare o pune acolo din nou.* |
| **Trimite-o oricum pe a mea** | Pentru o peșteră, o zonă sau un loc schimbat și pe server, când telefonul a primit versiunea serverului. Întreabă întâi: **Trimiți totuși versiunea ta?** — *Următoarea sincronizare scrie versiunea ta peste cea mai nouă de pe Clubul Speo Example: numele, descrierea, proprietățile și poziția devin toate ale tale. Ce s-a schimbat acolo de la ultima ta sincronizare se pierde.* Apoi: **Versiunea ta pleacă la următoarea sincronizare.** Dacă cineva o schimbă din nou pe server înainte de asta, revine aici ca un conflict nou. |
| **Șterge** | Pentru ceva ce serverul nu a avut niciodată. **Ștergi această ciornă?** — *Serverul nu a avut-o niciodată. Dacă o ștergi, dispare de pe acest dispozitiv.* La o fotografie sau un document întrebarea este alta: *Serverul nu l-a avut niciodată. Dacă îl ștergi, dispare din aplicație pe acest dispozitiv. Fișierul tău rămâne pe telefon, dar aplicația nu îl mai arată.* Un fișier descărcat de pe server se șterge împreună cu el, în afară de cazul în care alt document de pe telefon folosește același fișier. Pentru ceva șters pe server: **O ștergi și de aici?** — *Serverul nu o mai are. Dacă o ștergi, dispare de pe acest dispozitiv, cu tot ce conține și cu modificările tale netrimise.* O peșteră sau un loc doar mutat într-o zonă ștearsă, pe care serverul încă îl are, rămâne pe dispozitiv, în afara zonei. Pentru o fotografie sau un document atașat din nou de o arhivă: *Serverul nu mai arată fotografia sau documentul acolo. Dacă ștergi, dispare din acel loc pe acest dispozitiv; fotografia sau documentul rămâne.* |
| **Șterge punctul meu** | Pentru un al doilea punct pe același loc. Punctul dumneavoastră pleacă, iar cel al serverului sosește la următoarea sincronizare. Un loc la stația unui model 3D primește în schimb **Elimină stația mea**. |

Nimic nu se hotărăște în locul dumneavoastră. Până alegeți, fiecare element
rămâne pe telefon așa cum l-ați lăsat și nu este trimis din nou — o peșteră
nouă respinsă rămâne o ciornă locală. Când nu mai rămâne nimic, pagina scrie
**Nimic nu așteaptă decizia ta.**

Cât timp rulează o sincronizare, butoanele sunt inactive și pagina scrie
*Disponibil după ce se termină sincronizarea*: rularea rezolvă aceste
elemente cu răspunsurile serverului, iar o alegere făcută la jumătate ar fi
anulată de ele. Pagina arată ce a rezolvat rularea după ce aceasta se
termină.

## Uită

**Uită** de pe cardul serverului întreabă mai întâi:

> **Uiți acest server?**
> Peșterile rămân pe acest dispozitiv. Se șterg autentificarea salvată și tot
> ce ține minte dispozitivul despre discuția cu acel server.

Apăsați **Uită** pentru a confirma sau **Anulează**.

**Ce elimină:** numele și adresa serverului, autentificarea salvată pentru
el, selecția pe care ați ales-o, setarea **Trimite peșterile explorate în
altă parte** și cele trei comutatoare pentru fișiere, pozițiile de citire
ale acestui dispozitiv, evidența lui despre ce rânduri deține deja serverul
și la ce versiune, modificările care așteaptă verificarea și elementele de
pe **Necesită o decizie**, lista speologilor clubului și speologul ales
pentru fiecare utilizator al telefonului, lista fotografiilor și
documentelor de pe server, fișierele trimise pe jumătate și ce știa despre
turele și hărțile pe care le au amândoi în comun.

**Ce nu elimină:** nicio peșteră, zonă, loc, document, fotografie, hartă sau
tură — inclusiv fișierele descărcate și turele și hărțile citite de pe
server. Nu se șterge nimic din baza dumneavoastră de date și absolut nimic de
pe server — registrul clubului rămâne neatins, iar celelalte dispozitive
autentificate la el merg mai departe ca înainte. O modificare reținută
pentru un verificator rămâne reținută acolo; telefonul doar nu o mai
numără.

Nu se poate anula, dar nu se pierde nimic de valoare: puteți adăuga serverul
din nou și vă puteți autentifica.

Lucruri la care să vă așteptați dacă o faceți. Lista de ture nu mai
deosebește turele altui telefon de ale dumneavoastră, așa că nu mai sunt
ascunse. Iar dispozitivul a uitat ce conveniseră el și serverul că spune
fiecare rând comun, așa că următoarea sincronizare începe acea discuție de
la zero, iar la acea primă citire versiunea serverului pentru un rând pe
care îl dețin ambele părți se scrie peste cea locală. Acolo unde cele două
copii au venit din aceeași origine — exact cazul de după o uitare și o
readăugare — o modificare făcută între timp pe telefon poate fi înlocuită de
textul serverului. Sincronizați înainte de a uita sau trimiteți din nou
modificările în sus după aceea.

## Depanare

- **Ambele butoane de rulare sunt gri** — nu a fost aleasă nicio selecție.
  Apăsați **Alege** la **Peșterile purtate de dispozitiv**.
- **„Autentifică-te mai întâi pe server”** — apăsarea butonului **Alege** are
  nevoie de o sesiune activă. Autentificați-vă, apoi alegeți.
- **„Această instalare vorbește versiunea X a protocolului de sincronizare,
  iar această aplicație vorbește Y. Una dintre ele trebuie actualizată.”**
  [„This installation speaks version X of the sync protocol and this
  application speaks Y. One of them needs updating.”] — serverul și aplicația
  sunt din generații diferite și nu vor vorbi până când una dintre ele nu
  este actualizată. Nimic de pe acest ecran nu schimbă asta.
- **O rulare se încheie cu „La același nivel cu serverul”, dar lipsește o
  peșteră** — apăsați **Citește tot**. Permisiunile acordate pe server sunt
  invizibile pentru o rulare obișnuită.
- **Tot ce trimiteți este refuzat** — verificați clubul speologic al
  selecției, ca mai sus, și verificați că acel cont are voie să scrie în acea
  parte a registrului.
- **Nimic din ce trimiteți nu ajunge, dar nici nu se refuză ceva** — o
  peșteră cu adevărat nouă nu este trimisă decât dacă **Trimite peșterile
  explorate în altă parte** este pornit. Dacă rezultatul spune că ceva
  așteaptă verificarea, a ajuns pe server și așteaptă un verificator.
- **Fotografiile nu pleacă niciodată** — verificați **Trimite fotografiile
  și documentele** și că **Ce oferă serverul** arată **Trimiterea
  fotografiilor și documentelor** ca **Oferit**. Departe de Wi-Fi, cu
  **Întreabă înainte de a folosi datele mobile** oprit, ele așteaptă Wi-Fi.
- **Nicio secțiune „Pe server” sub documentele unei peșteri** — instalarea
  nu oferă **Fotografii și documente**, nu există acolo nimic ce nu aveți
  deja sau nu a rulat nicio sincronizare de când a fost adăugat.
- **Nicio căsuță „Speolog pe …” la editarea unui utilizator** — utilizatorul
  este nou (salvați-l întâi) sau instalarea nu oferă **Persoane** contului
  dumneavoastră. Rulați o sincronizare după ce începe să le ofere.
- **Lipsesc turele altui telefon** — sunt ascunse; porniți **Arată turele
  de pe …** în lista de ture.
- **Lipsesc punctele de pe o hartă** — harta arată o imagine redusă de pe
  server; nota de deasupra hărții o spune. Punctele sunt în continuare
  salvate.
- **Pagina Necesită o decizie nu poate fi găsită** — se deschide doar de pe
  cardul **Necesită atenția ta**. Rulați o sincronizare; tot ce mai
  așteaptă este numărat din nou.
- **Numerele par mai mici decât v-ați așteptat** — cardul numără ce a fost
  primit, trimis și șters. Rândurile trimise de server pe care această
  versiune a aplicației nu le modelează și rândurile reținute pentru că aveți
  o modificare proprie netrimisă nu sunt numărate nicăieri pe ecran. Nici
  fișierele descărcate din **Pe server** nu sunt numărate.

## Asperități în această versiune

Spuse pe față, ca să nu fiți surprins:

- Ecranul ține un singur server; nu există listă și nici selector de
  implicit.
- După ce o selecție este aleasă, rândul arată identificatorul ei, nu numele.
- Nu există detaliu de progres și nici jurnal al unei rulări — doar numerele
  finale.
- Nu există vedere de îmbinare pentru un rând care s-a schimbat de ambele
  părți.
- Rapoartele de duplicate și refuzurile trăiesc doar până la închiderea
  aplicației.
- Pagina **Necesită o decizie** se deschide doar de pe cardul **Necesită
  atenția ta**, așa că după repornirea aplicației aveți nevoie de o
  sincronizare ca să ajungeți la ea.
- Speologul ales pentru un utilizator al telefonului poate fi schimbat, dar
  nu șters de pe telefon.
- Comutatorul care arată turele altui telefon nu este ținut minte.
- Seturile, rădăcinile și cluburile speologice se creează și se modifică în
  interfața web a instalării, niciodată aici.

## Vezi și

- [Sincronizare FTP / SFTP](ftp-sync.md)
- [Sincronizarea manuală și istoricul modificărilor](sync-and-change-log.md)
- [Partajarea datelor între echipe](../workflows/sharing-data.md)
- [Export, import și copie de siguranță a bazei de date](database-export-import.md)
- [Peșteri și zone de peșteră](caves-and-areas.md)
- [Documente](documents.md)
- [Ture](trips.md)
- [Hărți](raster-maps.md)
- [Utilizatori](users.md)
- [Modele 3D de topografie](3d-models.md)
- [Setări](settings.md)
