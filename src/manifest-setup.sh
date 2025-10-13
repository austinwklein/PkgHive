#!/usr/bin/env bash
# Setup script for PkgHive nodes
# Usage: ./setup_pkghive.sh [--node=<number>]
# Defaults to node=0 if not specified. Number should be 0-9 (case-insensitive for the argument, but digits only).

# Default node
NODE=0

# Parse arguments
for arg in "$@"; do
    case $arg in
        --node=*|--NODE=*)
            # Extract the value after '=', make lowercase for case-insensitivity
            NODE_VALUE=$(echo "${arg#*=}" | tr '[:upper:]' '[:lower:]')
            # Check if it's a digit 0-9
            if [[ $NODE_VALUE =~ ^[0-9]$ ]]; then
                NODE=$NODE_VALUE
            else
                echo "Error: --node must be a digit from 0 to 9."
                exit 1
            fi
            ;;
        *)
            echo "Usage: $0 [--node=<number> (0-9)]"
            exit 1
            ;;
    esac
done

echo "Setting up PkgHive for Node-$NODE"

# Setup directory
sudo mkdir -p /var/cache/pkghive
sudo rm -rf /var/cache/pkghive/*
sudo chown -R root:austinwklein /var/cache/pkghive
sudo chmod -R 2775 /var/cache/pkghive

# Function to create package files
create_package() {
    local pkg_name=$1
    local version=$2
    echo "{\"version\": \"$version\"}" | sudo tee "/var/cache/pkghive/$pkg_name.json" > /dev/null
    sudo chmod 775 "/var/cache/pkghive/$pkg_name.json"
}

# Case block for each node (0-9), each with 10 packages (real Linux package names)
# Versions are varied: Node-0 has some high versions (e.g., vim newest at 3.0), but most are older or mid-range.
# Other nodes have updates, simulating a network where no single node has all latest.
case $NODE in
    0)
        # Node-0: Base case, vim has the absolute newest (3.0), others older/mid
        create_package "vim" "3.0"
        create_package "nano" "1.0"
        create_package "curl" "1.5"
        create_package "htop" "2.0"
        create_package "git" "1.2"
        create_package "python3" "3.1"
        create_package "apache2" "1.8"
        create_package "nginx" "1.1"
        create_package "mysql-server" "2.2"
        create_package "postgresql" "1.3"
        ;;
    1)
        # Node-1: nano and curl newest, others vary
        create_package "vim" "2.5"
        create_package "nano" "2.5"
        create_package "curl" "2.0"
        create_package "htop" "1.8"
        create_package "git" "1.5"
        create_package "python3" "3.0"
        create_package "apache2" "1.9"
        create_package "nginx" "1.0"
        create_package "mysql-server" "2.0"
        create_package "postgresql" "1.2"
        ;;
    2)
        # Node-2: htop and git newest
        create_package "vim" "2.8"
        create_package "nano" "1.5"
        create_package "curl" "1.8"
        create_package "htop" "2.5"
        create_package "git" "2.0"
        create_package "python3" "3.9"
        create_package "apache2" "1.7"
        create_package "nginx" "1.2"
        create_package "mysql-server" "1.8"
        create_package "postgresql" "1.1"
        ;;
    3)
        # Node-3: python3 and apache2 newest
        create_package "vim" "2.0"
        create_package "nano" "2.0"
        create_package "curl" "1.9"
        create_package "htop" "2.2"
        create_package "git" "1.8"
        create_package "python3" "3.5"
        create_package "apache2" "2.2"
        create_package "nginx" "1.1"
        create_package "mysql-server" "1.9"
        create_package "postgresql" "1.0"
        ;;
    4)
        # Node-4: nginx and mysql-server newest
        create_package "vim" "2.3"
        create_package "nano" "1.8"
        create_package "curl" "1.7"
        create_package "htop" "1.9"
        create_package "git" "1.7"
        create_package "python3" "3.2"
        create_package "apache2" "1.5"
        create_package "nginx" "2.0"
        create_package "mysql-server" "2.5"
        create_package "postgresql" "1.5"
        ;;
    5)
        # Node-5: postgresql and vim (partial) updates
        create_package "vim" "2.9"
        create_package "nano" "1.7"
        create_package "curl" "1.6"
        create_package "htop" "2.1"
        create_package "git" "1.9"
        create_package "python3" "3.8"
        create_package "apache2" "2.0"
        create_package "nginx" "1.5"
        create_package "mysql-server" "2.1"
        create_package "postgresql" "2.0"
        ;;
    6)
        # Node-6: Mixed, nano and htop updates
        create_package "vim" "2.1"
        create_package "nano" "2.2"
        create_package "curl" "1.4"
        create_package "htop" "2.3"
        create_package "git" "1.6"
        create_package "python3" "3.3"
        create_package "apache2" "1.6"
        create_package "nginx" "1.8"
        create_package "mysql-server" "1.7"
        create_package "postgresql" "1.7"
        ;;
    7)
        # Node-7: curl and apache2 updates
        create_package "vim" "2.2"
        create_package "nano" "1.9"
        create_package "curl" "2.1"
        create_package "htop" "1.7"
        create_package "git" "1.4"
        create_package "python3" "3.7"
        create_package "apache2" "2.1"
        create_package "nginx" "1.3"
        create_package "mysql-server" "2.3"
        create_package "postgresql" "1.4"
        ;;
    8)
        # Node-8: git and mysql-server updates
        create_package "vim" "2.4"
        create_package "nano" "2.1"
        create_package "curl" "1.3"
        create_package "htop" "2.0"
        create_package "git" "1.8"
        create_package "python3" "3.12"
        create_package "apache2" "1.8"
        create_package "nginx" "1.9"
        create_package "mysql-server" "2.4"
        create_package "postgresql" "1.6"
        ;;
    9)
        # Node-9: python3 and nginx updates
        create_package "vim" "2.6"
        create_package "nano" "1.6"
        create_package "curl" "1.2"
        create_package "htop" "1.6"
        create_package "git" "1.3"
        create_package "python3" "3.13"
        create_package "apache2" "1.4"
        create_package "nginx" "1.7"
        create_package "mysql-server" "1.6"
        create_package "postgresql" "1.9"
        ;;
    *)
        echo "Error: Invalid node number $NODE. Must be 0-9."
        exit 1
        ;;
esac

echo "PkgHive setup complete for Node-$NODE. 10 packages created in /var/cache/pkghive/"