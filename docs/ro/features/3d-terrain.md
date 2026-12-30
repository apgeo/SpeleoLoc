# Teren 3D

[← Înapoi la cuprins](../README.md)

Vederea Teren 3D arată versantul cu peștera în el: galeriile acolo unde se
află sub pământ, intrarea pe pantă. Funcționează fără conexiune după ce
relieful locului este pe telefon.

> Notă: nu orice versiune a aplicației are această vedere. Fără ea lipsesc
> butonul **Teren 3D** și **Setări → Zone de teren**, iar restul rămâne la
> fel. Ele lipsesc și pe telefoanele mai vechi de Android 8 sau iOS 15.

## Deschiderea

Butonul **Teren 3D**, un munte mic, se află în patru locuri:

| Unde | Ce se deschide |
|---|---|
| Bara de deasupra listei de locuri a unei peșteri | Acea peșteră |
| Bara de instrumente a [hărții peșterilor](surface-map.md) | Peștera locului atins ultima dată sau relieful din mijlocul hărții, dacă nu este selectat niciun loc |
| Cardul unui loc de pe harta peșterilor | Peștera acelui loc |
| Bara de sus a [vizualizatorului de modele 3D](3d-models.md) | Peștera, cu modelul pe care îl priviți |

Se poate deschide și o peșteră fără model 3D: vedeți atunci relieful și
intrările ei. Modelul este un fișier `.lox` sau `.3d`, atașat așa cum scrie la
[Modele 3D de topografie](3d-models.md#atașarea-unui-model). Dacă peștera are
mai multe, o etichetă spune care este desenat.

## Descărcarea reliefului

Relieful nu vine cu aplicația. Îl descărcați o singură dată, în pătrate fixe
de circa 39 × 28 km (în România), și rămâne pe telefon.

- **Pentru o peșteră.** Deschideți vederea. Dacă relieful lipsește, ea spune
  **Aici nu există încă relief** și oferă **Descarcă relieful**. Se descarcă
  numai pătratul în care se află peștera.
- **Pentru mai multe locuri.** Mergeți la **Setări → Zone de teren → Alege pe
  hartă**, atingeți pătratele dorite, apoi **Descarcă**. Punctele roșii sunt
  intrările peșterilor dumneavoastră. Butonul cu grilă din bara de sus a
  vederii deschide aceeași hartă.

Înainte să descarce ceva, aplicația spune cât este, de unde vine și ce află
acel site. Munții ocupă mai mult decât câmpia:

| Pentru un pătrat | De descărcat | Păstrat pe telefon |
|---|---|---|
| De la Mapterhorn | 7–14 MB | 2–17 MB |
| De la un server SilexGIS | 2–15 MB | 1–11 MB |

Țineți aplicația deschisă până la finalul descărcării; ecranul rămâne aprins
în acest timp. Dacă telefonul ar putea folosi date mobile, întrebarea o spune.
O descărcare pornită pe Wi-Fi se oprește când telefonul iese din rețea.
Avertismentul lipsește numai dacă aveți servere SilexGIS și **Doar prin
Wi-Fi** este oprit la toate.

### Relief mai detaliat

Pentru o zonă mică puteți adăuga un relief cu mai multe detalii. Pe harta cu
pătrate atingeți **Relief mai detaliat…** și desenați un dreptunghi cu un
deget. Apoi îi puteți trage colțurile. Aplicația spune cât ocupă; un
dreptunghi prea mare trebuie micșorat.

- Relieful mai detaliat nu există peste tot. Dacă lipsește, aplicația o spune
  și ține minte.
- Vine numai de la Mapterhorn și are nevoie de relieful obișnuit al aceluiași
  pătrat, tot de acolo. Dacă acesta lipsește, se descarcă și el.
- Unde vederea desenează relieful unui server SilexGIS, cel mai detaliat nu se
  potrivește.

### Ce este pe telefon

**Setări → Zone de teren** arată pătratele și relieful mai detaliat, cu
peșterile, mărimea și data lor. Atingeți o zonă ca să vedeți de unde provine
relieful, pentru **Descarcă din nou** sau pentru **Șterge zona**. Odată cu un
pătrat se șterge și relieful mai detaliat de pe el.

Relieful nu intră în exporturi, în arhivele de sincronizare și nici în copia
de siguranță a telefonului. Pe un telefon nou îl descărcați din nou.

## De unde vine relieful

- **Mapterhorn** (mapterhorn.com) este un serviciu deschis cu altitudini din
  toată lumea.
- **Serverul dumneavoastră SilexGIS** poate oferi un relief al lui, dacă
  sunteți autentificat și clubul l-a pregătit.

Cât timp un server oferă relief, **Setări → Zone de teren** arată **De unde se
ia relieful**: **Serverul SilexGIS, unde are relief**, **Mapterhorn, serviciul
deschis** sau **Întreabă de fiecare dată**, care este varianta implicită. Dacă
serverul nu are nimic pentru un loc sau nu răspunde, aplicația oferă
Mapterhorn.

### Ce află fiecare site

| Site | Ce vede |
|---|---|
| Mapterhorn, relief obișnuit | Ce pătrate cereți și adresa de internet a telefonului. Nu și numele dumneavoastră sau locul din pătrat în care se află o peșteră |
| Mapterhorn, relief mai detaliat | Dreptunghiul exact. Unul mic în jurul unei peșteri arată cam unde este ea. Dacă asta contează, desenați-l mai mare, cu peștera departe de mijloc |
| Serverul dumneavoastră SilexGIS | Ce pătrate cereți și adresa de internet a telefonului. Poate ști că sunteți dumneavoastră |
| Alt site, pe care serverul își ține relieful | La fel ca Mapterhorn. Aplicația îi spune numele și nu îl întreabă nimic înainte să fiți de acord. Datele de autentificare nu ajung niciodată acolo |

Dacă dreptunghiul conține intrarea unei [peșteri
protejate](silexgis-sync.md#peșteri-protejate), aplicația o spune înainte să
descărcați.

Aplicația își întreabă și serverele SilexGIS ce relief au acum. O face când
deschideți **Zone de teren** sau harta cu pătrate, înainte de o descărcare și
când vederea 3D desenează relieful unui server. Întrebarea nu spune ce loc
priviți. Fără conexiune se renunță la ea, iar vederea se deschide oricum.

### Câte o sursă o dată

Vederea nu îmbină niciodată relieful din două surse, pentru că altitudinile
lor nu se potrivesc. Dacă un pătrat este pe telefon din mai multe surse, se
desenează cel descărcat ultimul. Pătratele din apropiere din altă sursă rămân
goale, iar o notă spune ce sursă este desenată. La fel este și cu două
versiuni ale reliefului unui server.

### Copii care nu mai sunt la zi

Un server își poate înlocui sau retrage relieful. Copia dumneavoastră
funcționează în continuare. Lista o spune atunci, iar harta arată pătratul cu
maro. **Descarcă din nou** arată întâi ce este acum acolo. Versiunea nouă ia
locul celei vechi, în afară de cazul în care aceea are în mod clar mai mult
din pătrat; atunci se păstrează cea veche. Aplicația poate observa asta numai
cât timp serverul răspunde.

## Unde este desenată peștera

### La poziția topografiată

Un model venit din SilexGIS își poate aduce poziția din topografie: locul,
altitudinea și direcția nordului. Peștera este desenată atunci acolo. Nu are
eticheta **Așezată aproximativ** și nu poate fi mutată cu mâna. Dacă ați
mutat-o cu mâna înainte, corecția se păstrează, dar nu este folosită.

- **Înălțime estimată** înseamnă că topografia spune unde este peștera, dar nu
  și la ce altitudine. Peștera este atunci pusă pe relief după intrarea ei,
  dacă intrarea este pusă la o stație a modelului; nu are nevoie de coordonate
  pentru asta. Altfel se folosește o stație pe care topografia o marchează ca
  intrare sau, dacă nu există, cea mai înaltă. Atingeți eticheta ca să vedeți
  care.
- Dacă coordonatele unei intrări sunt la peste 100 m de locul unde o pune
  topografia, o notă spune la ce distanță. Peștera rămâne unde spune
  topografia. Pot fi greșite coordonatele, stația sau poziția topografiei.
- Dacă două dintre serverele dumneavoastră SilexGIS dau aceluiași fișier
  poziții diferite, o notă spune cât de departe sunt una de alta și a cui
  poziție este desenată.
- Dacă o peșteră are și un `.lox`, și un `.3d` ale aceleiași topografii, se
  desenează cel care are poziție topografiată, altfel `.lox`-ul. SilexGIS nu
  dă poziție unui `.3d` făcut împreună cu un `.lox`. Dacă deschideți chiar
  dumneavoastră acel `.3d`, el este așezat după intrare.
- După ce clubul înlocuiește un model, poziția nouă este folosită de îndată ce
  și fișierul nou este pe telefon.

O peșteră din SilexGIS care încă poartă eticheta **Așezată aproximativ** ține
de obicei de un model pe care SilexGIS l-a citit înainte să poată face asta.
După actualizarea serverului, un administrator rulează acolo o singură dată
**Administrare → Întreținere → Datele topografiilor**; pozițiile sosesc apoi
la următoarele sincronizări.

### După intrare

Orice altă peșteră atârnă de o intrare, iar eticheta spune **Așezată
aproximativ**. Este nevoie de două lucruri:

1. unul dintre locurile peșterii este marcat ca intrare și are coordonate;
2. acea intrare este pusă la stația ei din model, vedeți
   [Punctele peșterii pe model](3d-models.md#punctele-peșterii-pe-model).

Dacă lipsește unul, o notă spune care, iar butonul ei vă duce la pagina
potrivită. Intrarea este pusă pe relieful desenat acolo, iar nordul este luat
din fișierul topografiei. Peștera poate fi deci cu câțiva metri alături sau
puțin rotită.

### Mutarea cu mâna

**Mută, rotește** există numai la o peșteră care atârnă de o intrare. Cât timp
o mutați, nordul este sus.

- Trageți pe suprafața de mutare sau atingeți săgețile ei, câte un metru o
  dată.
- **Înălțime** merge în pași de jumătate de metru, **Rotire** în pași de un
  grad sau cu glisorul.
- **Peștera atârnă de** alege altă intrare, dacă se pot folosi mai multe.
- **Anulează tot** renunță la corecție. **Salvează** o păstrează pentru
  această intrare.

Corecția rămâne pe acest telefon și nu se sincronizează. Dacă se schimbă mai
târziu intrarea, stația ei sau fișierul modelului, o notă vă cere să
verificați așezarea și să o salvați din nou.

## Privitul în jur

Cu un deget mutați terenul, cu două îl apropiați sau îl depărtați. Două degete
mișcate în sus sau în jos înclină vederea, iar rotite o rotesc. Atingeți
marcajul unei intrări ca să îi vedeți numele.

| Buton | Ce face |
|---|---|
| **Decupat** | Decupează relieful de deasupra peșterii. Când este oprit, relieful este transparent |
| **Pereți** | Arată sau ascunde pereții galeriilor, dacă fișierul îi are |
| **Traseu** | Arată sau ascunde linia topografiei |
| **Nordul sus** | Rotește vederea cu nordul în sus |
| **Toată peștera** | Aduce toată peștera în vedere. Fără o peșteră, butonul este **Înapoi la loc** |
| **Mută, rotește** | Vedeți [Mutarea cu mâna](#mutarea-cu-mâna) |

**Decupat** nu merge pe orice telefon. Dacă al dumneavoastră nu poate, o notă
o spune și relieful rămâne transparent. Merge și numai de sus: dacă priviți
prea razant sau de dedesubt, o notă vă cere să priviți mai de sus.

## Hărți pe relief

Butonul **Straturi** alege ce se așază pe relief. Alegerea se păstrează pe
telefon, separat de cea a hărții peșterilor.

- **Relief umbrit** este relieful simplu. Nu are nevoie de conexiune.
- **Hărțile dumneavoastră** sunt
  [fișierele MBTiles](../workflows/mbtiles-layers.md) făcute din imagini. Nici
  ele nu au nevoie de conexiune.
- **Hărți online** sunt cele ale hărții peșterilor. Vederea nu le păstrează,
  așa că au nevoie de conexiune de fiecare dată, iar autorul hărții vede ce
  locuri priviți. Dacă harta nu poate fi obținută, se arată relieful umbrit.
- **Intrările altor peșteri** le marchează acolo unde există relief.

### Peșteri protejate

Dacă serverul clubului a marcat peștera ca
[protejată](silexgis-sync.md#peșteri-protejate), o hartă online aleasă mai
devreme nu se așază singură peste ea: autorul hărții ar vedea unde este
peștera. O notă oferă **Afișează acum harta pentru această peșteră**. Este
valabil până părăsiți vederea. La fel se întâmplă cât timp aplicația nu știe
încă ce peșteri sunt protejate.

## Fără conexiune

| Funcționează | Are nevoie de conexiune |
|---|---|
| Relieful de pe telefon, și cel mai detaliat | Descărcarea reliefului |
| Peștera, pereții și linia topografiei | Hărțile online |
| Mutarea peșterii cu mâna | Aflarea dacă un server are un relief mai nou |
| Relieful umbrit și hărțile MBTiles proprii | |

Descărcați deci înainte de plecare relieful și, dacă este încă numai pe
SilexGIS, modelul.

## Limite

- **Topografii mari.** Un fișier `.3d` de peste 32 MB, un fișier `.lox` de
  peste 128 MB sau o topografie cu peste un milion de vize nu se desenează. La
  peste un milion de triunghiuri de perete se desenează numai linia
  topografiei.
- **Pereții** vin din fișierele `.lox`. Dintr-un fișier `.3d` se desenează
  numai linia topografiei.
- **Profilurile desfășurate** nu pot fi așezate pe relief. Vizualizatorul de
  modele 3D le poate totuși deschide.
- **O componentă de browser veche.** Pe Android vederea are nevoie de
  **Android System WebView** sau Chrome de la versiunea 90. Dacă este mai
  veche, vederea o spune; actualizați-o din magazinul de aplicații.
- **Memoria.** Dacă telefonul oprește grafica, vederea se desenează din nou.
  Dacă se întâmplă de două ori la rând sau telefonul închide vederea, închideți
  alte aplicații și atingeți **Reîncearcă**.
- **Nu se poate:** relief pe care nu l-ați descărcat, mai multe modele de
  peșteră odată, poziția dumneavoastră, redarea unei ture pe relief sau
  trimiterea la SilexGIS a unei așezări făcute cu mâna. Pentru locuri,
  fotografii și ture pe model folosiți
  [vizualizatorul de modele 3D](3d-models.md).

Butonul **De unde provine acest relief** (©) din bara de sus arată cine a
făcut relieful și harta pe care le vedeți. Licențele programelor din spatele
vederii sunt la **Despre → Licențe**.

## Vezi și

- [Modele 3D de topografie](3d-models.md)
- [Harta peșterilor](surface-map.md)
- [Server de club (SilexGIS)](silexgis-sync.md)
- [Folosirea straturilor MBTiles offline](../workflows/mbtiles-layers.md)
- [Setări](settings.md#zone-de-teren)
