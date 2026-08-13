extends RefCounted
## Huella del build. La sobrescribe deploy.ps1 en cada exportaciÃ³n.
##
## Es un .gd y no un .txt a propÃ³sito: los archivos sueltos no entran en el
## paquete exportado salvo que se los incluya explÃ­citamente, y un script sÃ­ se
## compila siempre. La primera versiÃ³n de esto usaba un .txt y el cliente
## exportado reportaba "dev", con lo cual el servidor lo rechazaba a Ã©l y no al
## que estaba viejo.
##
## En el repositorio queda siempre en "dev": las corridas desde el editor no
## necesitan huella porque las dos puntas salen del mismo cÃ³digo.
const ID := "20260811-173000"
