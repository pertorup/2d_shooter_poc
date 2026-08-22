extends RefCounted
## Huella del build. La sobrescribe deploy.ps1 en cada exportaciÃƒÂ³n.
##
## Es un .gd y no un .txt a propÃƒÂ³sito: los archivos sueltos no entran en el
## paquete exportado salvo que se los incluya explÃƒÂ­citamente, y un script sÃƒÂ­ se
## compila siempre. La primera versiÃƒÂ³n de esto usaba un .txt y el cliente
## exportado reportaba "dev", con lo cual el servidor lo rechazaba a ÃƒÂ©l y no al
## que estaba viejo.
##
## En el repositorio queda siempre en "dev": las corridas desde el editor no
## necesitan huella porque las dos puntas salen del mismo cÃƒÂ³digo.
const ID := "20260822-201842"
