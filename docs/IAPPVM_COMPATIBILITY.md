# iAppVM 兼容性适配

状态：iOS 1.1.3 (13) 已发布，维护者确认同一登录引擎的构建 11 在 iAppVM 登录成功；完整下载、解密与其他真机安装环境仍待验收。

兼容目标仅为 iAppVM。虽然 iAppVM 基于 LiveContainer 修改，但上游 LiveContainer 及其他分支拥有独立实现、签名和运行配置，不能继承 iAppVM 的验证结论。通用 LiveContainer 环境需单独复现并记录版本后才能评估。

## 当前证据

当前 iAppVM 运行组合返回 `login/unicorn-executable-memory phase=5 errno=13 page=16384`：首次写入后切为 RX 成功，切回 RW 并再次写入后，第二次 RX 被拒绝。原生 Unicorn 也需要重复切换，移除预检不能解决该路径。

iAppVM 源于 LiveContainer，但项目适配、验证和支持范围始终针对 iAppVM。应用加载成功与运行中反复生成代码是不同能力。WebKit / WebAssembly 独立探针已由维护者在 iAppVM / iOS 18.1.1 报告通过：legacy SAP 固定文本签名耗时 7 秒。此结果只验证 iAppVM 上探针覆盖的加密能力。

## 独立兼容性探针

`IPA Compatibility Probe` 使用独立 Bundle ID 和临时随机测试身份，不接受 Apple ID 或密码。测试会连接 Apple 公共验证服务，并签名固定测试文本；不会修改 JIT 或签名配置。只分享固定阶段、结果、系统版本和耗时，临时身份及状态在结束后删除。

准备好 [构建文档](BUILDING.md) 所述运行资源后：

```sh
python3 scripts/build-compatibility-probe.py
python3 scripts/build-compatibility-probe.py --platform simulator
```

设备包位于 `dist/compatibility-probe/IPA-Compatibility-Probe-0.1.0-unsigned.ipa`，附 SHA256SUMS。将包导入当前 iAppVM，按已有签名流程启动，点击“开始检查”，然后分享结果文本，并注明 iAppVM、设备与系统版本。无需覆盖 IPA Decrypt 或修改账户数据。

检查顺序：

1. `web-runtime`：本地资源服务器与 WKWebView 初始化。
2. `amd-headers`：WebAssembly 设备证明上下文；空状态允许返回需要注册的状态。
3. `sap-sign-legacy`：与 App Store 相应的 legacy SAP 建立及固定文本签名。

模拟器基线：iOS 26.3.1，连续两次 `result=passed`，约 3 秒和 2 秒。设备 arm64 包构建与运行资源校验通过。iAppVM / iOS 18.1.1 探针由维护者报告通过，耗时 7 秒；不以探针结果替代完整 App 验收。

## 完整 App 兼容实现

iOS 原生引擎新增 TCI（Tiny Code Interpreter）后端，默认构建使用解释执行，不申请动态可执行内存。沿用现有 Go App Store 协议、账户与会话存储；macOS 引擎保持原状。原 JIT 构建仍保留内存预检，TCI 则执行实际 ARM64 指令与寄存器自检。

选择该方案是因为完整 App Store 请求构造同样依赖原生引擎；仅替换 WebKit SAP 签名不足以覆盖全流程。

已完成：

- 主机注入测试拒绝所有新增 PROT_EXEC 映射与保护变更后，TCI 指令、内存、钩子、嵌套引擎及重复执行通过；原 JIT 对照失败。此为故障注入，不等同于 iOS 内核权限环境。
- 同一拒绝条件下，kbSync、无账户 AMD 注册、36 项框架请求构造及引擎／钩子／超时检查通过。
- iPhone 与模拟器原生库、完整 iOS App 编译通过；模拟器无账户 SAP 签名成功，返回 `backend=tci`。
- 离线源代码测试与安装包结构校验通过。

发布：[iOS 1.1.3 未签名 IPA](https://github.com/Re13orn/IPA-Decrypt/releases/download/v1.2.5/IPA-Decrypt-iOS-1.1.3-unsigned.ipa)，构建 13。它是完整 App，不是上述独立探针。

在原有 iAppVM 安装流程中导入完整安装包，依次验证登录、验证码、历史版本、下载及凭据解密，并记录 iAppVM 版本、设备和系统。无需向维护者提供密码、验证码或凭据内容。维护者已确认 iAppVM 登录成功；真机 TrollStore 与完整下载、解密流程尚未验收，解释器在容器中的内存及性能表现也待实测。

参考：[iAppVM 项目](https://github.com/Re13orn/iAppVM) · [设备签名说明](https://github.com/Re13orn/iAppVM/blob/main/docs/DEVICE-SIGNING.md)

## 构建 10 的后续反馈

维护者在 iAppVM 完整 App 中报告 `login/provisioning-assets`。这与早先的动态执行权限预检错误不同，表示原生登录资源准备失败。该代码未细分下载、临时目录与缓存错误，因此不能据此认定是手机网络或存储问题。此前模拟器 SAP 检查不能排除已有缓存的影响。

构建 11 改为随包提供资源归档，由 Swift 传入当前 App 内的实际路径，Go 逐项校验读取。资源路径不再使用 HOME 或临时目录；安装包检查也覆盖这 7 项原生资源。后续维护者已确认构建 11 可以登录；下载与解密仍需单独验收。

构建 11 验证：模拟器 iOS 26.3.1 新独立沙盒依次完成 `assets-check`、`provisioning-check`、`sap-check`，三项均返回 `backend=tci`、无错误，合计 6 秒。主机在不可用 HOME / TMPDIR 下读取同一包内资源归档通过；最终 IPA 内 7 项原生资源逐项校验通过。记录见 [构建 11 验证](validation/2026-11-29-ios-bundled-assets.json)。
