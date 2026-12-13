# EasyPoint 官网在线更新

GitHub Pages 发布 `updates/` 下的静态文件。`updates/test/status.json` 用于确认测试目录已发布。客户端更新地址是 `https://easypoint.xyz/updates/test/manifest.json`，签名清单和安装包准备好以后才会生成该文件。

## 自管密钥测试通道

测试安装器和正式版使用各自独立的安装登记。测试通道的安装器由签名清单和 SHA-256 校验，正式通道还校验安装器的 Windows 代码签名。

在软件仓库里用 `release_update.ps1 -Channel test` 生成测试包，并在构建时写入 `https://easypoint.xyz/updates/test/manifest.json`。回环测试包绑定 `127.0.0.1`，需要在网站联调时按官网测试 URL 重新构建。准备网站文件时使用发布脚本打印的测试证书 SHA-256 指纹。

```powershell
.\_maintenance\Publish-EasyPointUpdate.ps1 -ReleaseDirectory $testRelease -Target test -TestSignerSha256 $testSignerPin -ValidateOnly
.\_maintenance\Publish-EasyPointUpdate.ps1 -ReleaseDirectory $testRelease -Target test -TestSignerSha256 $testSignerPin
```

先发布安装器，确认官网直接返回 HTTP 200 且哈希一致，再发布签名清单。官网的 `updates/test` 仍是公开的静态路径，仅向测试参与者发送测试安装器。

## 正式发布

正式安装器构建时写入 `https://easypoint.xyz/updates/stable/manifest.json`。在网站端用 `-Target stable` 准备文件，再按同样顺序发布。测试包和正式包使用各自的签名清单渠道和地址。

官网仓库是公开的。发布目录只需要签名清单和签名安装器，代码签名私钥、授权私钥和用户许可文件保存在各自的受控环境。GitHub 普通仓库拒绝超过 100 MiB 的单个文件，接近配额时考虑将两个资源一起迁到可直连的对象存储。
