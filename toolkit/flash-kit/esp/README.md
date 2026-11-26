# ESP 引导产物(2026-11-15)

| 文件 | 说明 |
|------|------|
| `grub.cfg` | ESP-only 版 GRUB 配置。内核和 initrd 都放 ESP(FAT),GRUB 全程不碰 ext4,内核自己用 `root=LABEL=LINUXROOT` 找根分区。 |
| `deploy2-run.log` | 第二轮部署(推镜像→重写 p5→内核/initrd 上 ESP→装 grub.cfg→一次性引导)的完整日志。 |
| `rootfs.img.sha256` | 镜像校验和。 |

镜像本体 8.59 GB 不入库,存放在:
`/Users/wangbj/projects/mipad2-linux-artifacts/rootfs.img`
sha256 `53e224d2ffff2827d2a11c314a86cf0bd2999cb81dc1129cdaba526389c6ae35`

重建命令见 `../scripts/build-rootfs.sh`(Docker + Ubuntu 24.04 rootfs + 6.8 官方内核 + 6.14 触摸内核)。

## 平板上的最终布局

- `X:\EFI\ubuntu\{shimx64.efi, grubx64.efi, mmx64.efi}` — Canonical 官方链
- `X:\EFI\ubuntu\grub.cfg`、`X:\boot\grub\grub.cfg` — 本目录的 grub.cfg
- `X:\boot\vmlinuz-6.8.0-149-generic`(15,108,488 B)
- `X:\boot\initrd.img-6.8.0-149-generic`(65,738,721 B)
- p5(Linux 分区,offset 114,317,852,672,10 GiB) — rootfs.img 原样写入,ext4 label `LINUXROOT`
