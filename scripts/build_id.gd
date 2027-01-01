extends RefCounted
## Huella del build. La sobrescribe deploy.ps1 en cada exportación.
##
## Es un .gd y no un .txt a propósito: los archivos sueltos no entran en el
## paquete exportado salvo que se los incluya explícitamente, y un script sí se
## compila siempre. La primera versión de esto usaba un .txt y el cliente
## exportado reportaba "dev", con lo cual el servidor lo rechazaba a él y no al
## que estaba viejo.
##
## En el repositorio queda siempre en "dev": las corridas desde el editor no
## necesitan huella porque las dos puntas salen del mismo código.
const ID := "20270101-162108"
