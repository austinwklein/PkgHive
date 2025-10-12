# Setup directory
sudo mkdir -p /var/cache/pkghive/

# create sample files (you may need sudo to write to /var/cache/pkghive)
echo '{"version": "1.0"}' | sudo tee /var/cache/pkghive/vim.json
echo '{"version": "1.1"}' | sudo tee /var/cache/pkghive/nano.json
echo '"8.4.0"' | sudo tee /var/cache/pkghive/curl.json   # simple string content supported
echo '{"some_meta": {"arch": "x86_64"}, "version": "3.2"}' | sudo tee /var/cache/pkghive/htop.json
