# overlay-ssh

The smallest useful change to the stock firmware: a key-only SSH server on the LAN side
(stock Dropbear, ports 2222 and 22022). No stock file is modified.

**You must add your own public key before building.** Copy the contents of your `.pub`
file (never the private key) to both of these files. They are git-ignored:

```
overlay-ssh/etc/dropbear/authorized_keys
overlay-ssh/root/.ssh/authorized_keys
```

The image build stops if they are missing.

建置前必須放入**你自己的公鑰**(`.pub` 檔的內容,絕對不是私鑰)到上面兩個檔案。
它們已列入 `.gitignore`,不會被提交;缺少時建置會停止。
