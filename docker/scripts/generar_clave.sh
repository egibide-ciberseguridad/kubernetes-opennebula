#!/bin/sh

mkdir -p ~/.ssh && chmod 0700 ~/.ssh

cd ~/.ssh || exit

if [ ! -f id_ed25519 ]; then
    ssh-keygen -f id_ed25519 -q -N ""
    chmod 400 id_ed25519
    echo
    echo "Nueva clave privada generada."
fi

echo
echo "Clave pública generada:"
echo

cat id_ed25519.pub
echo
