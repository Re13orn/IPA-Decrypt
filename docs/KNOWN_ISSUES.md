# 兼容性与已知问题

## 平台支持

| 平台 | 支持范围 | 验证情况 |
| --- | --- | --- |
| macOS | Apple Silicon · macOS 15+ | 已完成安装包、依赖及隔离组件检查 |
| iOS | iOS 16+ | 已完成当前版本真机包编译与资源检查，设备完整流程待验收 |

实体新设备的完整登录、下载、解密与分享流程仍待验收，详见 [兼容性记录](PORTABILITY.md)。

## macOS 15 安装

macOS 15 用户请安装 Mac 版 1.0.1 或更高版本；Mac 1.0.0 要求 macOS 26，无法在 macOS 15 上启动。1.0.1 同时重新构建了 USB 辅助组件，不应通过修改旧 App 的 Info.plist 绕过系统要求。

## 本机模型

本机模型按商店注册状态和许可证匹配，Apple ID 管理标签不能代替实际校验。通过 App 内其他登录会话获取的 IPA 可能不匹配；此时可导入对应的 16 字节凭据。系统版本可启动 App，也不代表所有 FairPlay 注册格式均可恢复。未知格式、错误模型或不匹配的许可证会拒绝处理。

## iOS App Store 设备证明

部分设备或签名环境不允许设备证明引擎执行写入后的内存。1.0.6 增强了这部分预检：不满足条件时停止操作并返回 `login/unicorn-executable-memory`，保留本地 IPA 与凭据处理功能。此更新不授予 JIT 权限，也不保证受限环境能够完成 App Store 登录。

[#3](https://github.com/Re13orn/IPA-Decrypt/issues/3) 的 iPhone 16 Pro Max / iOS 27.0.1、LCSign UDID 证书且未启用 JIT 的设备仍待回测。当前测试覆盖模拟权限拒绝，以及 iOS 26.3 模拟器上的实际 ARM64 引擎执行。

## 账户与服务

TestFlight 使用非公开客户端协议，会话建立及下载流程可能受到 Apple 服务调整影响。出现错误时，请提供诊断阶段码，以区分账户验证、会话交换和下载阶段。

App Store 会话恢复需要已保存的有效密码。服务器要求验证码或其他账户验证时，应用将转入交互式验证。

## 文件导入

iOS 18.1.1 的个别设备曾出现系统文件选择器及“文件”服务白屏或卡住。可使用十六进制方式导入凭据；系统文件服务异常时，重启设备后重试。触发条件仍在排查。

## 下载与任务恢复

任务重试支持重新发起处理。按字节断点续传、后台执行和进程中断后的恢复能力仍需进一步完善，各平台行为可能存在差异。

## macOS 安装

当前发行包采用 ad-hoc 签名，未公证。首次打开方式见 [安装指南](INSTALLATION.md)。曾出现 Finder 启动注册异常导致的打开失败，相关根因仍待确认。

## 本地数据与构建

iOS 数据位于应用沙盒；Mac 数据位于 Application Support，并设置目录及文件权限。已保存密码采用本机文件存储，相关保护范围见 [数据与隐私](PRIVACY.md)。

源码构建需另行准备生成库及外部运行资源，具体版本与内容摘要见 [依赖清单](DEPENDENCIES.md)。

## iOS 动态代码执行预检（#4）

诊断候选中 `login/unicorn-executable-memory phase=5 errno=13 page=16384` 表示：16 KiB 页面环境中，内存首次写入并切为 RX 成功，切回 RW 并再次写入后，第二次切为 RX 返回 EACCES。它发生在本地预检，不是 Apple 账户拒绝。

维护者反馈 vphone / iOS 26.1.0 和 iOS 26.3 模拟器上已可登录；当前 iAppVM 运行组合出现上述失败。后续独立 WebKit 探针在 iAppVM / iOS 18.1.1 报告通过，但 iAppVM 版本及设备型号未提供，不能推广为所有容器配置的结论。[iAppVM](https://github.com/Re13orn/iAppVM) 基于 LiveContainer 修改，但兼容支持与实测结论仅针对 iAppVM。上游 LiveContainer 及其他修改分支属于未验证环境；应用能启动也不等于具备引擎需要的重复代码生成能力。

原生 TrollStore 真机尚未验证，完整下载及解密也未因登录截图而视为通过。保留预检；不以移除检查、自动启用 JIT 或改变签名权限替代兼容性验证。详见 [诊断记录](validation/2026-11-29-issue4-diagnostics.json)。

iOS 1.1.3 (13) [兼容实现](IAPPVM_COMPATIBILITY.md) 默认使用原生 TCI 解释器，无需动态可执行内存。原 JIT 构建保留上述预检。构建 13 保持相同登录引擎与资源模型，并更新免费 App 许可证重试流程。主机故障注入及模拟器 SAP 签名已通过；维护者已确认构建 11 在 iAppVM 登录成功；TrollStore 原 issue 环境及完整下载、解密仍待验收。

### iAppVM 首次登录资源准备

构建 10 的完整 App 仍可能返回 `login/provisioning-assets`：原生资源首次提取路径未被独立 WebKit 探针覆盖。构建 11 改为读取安装包中的校验资源归档，避免在设备上解析恢复镜像；具体缺失、校验或读取错误返回 `login/assets-bundle-*`。维护者已确认 iAppVM 登录成功，完整下载、解密与原 issue 中的设备环境仍待回测。
