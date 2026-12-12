# 发布隐私边界

源码只通过 `Scripts/export_source.py` 导出。`Scripts/public-source-files.json` 明确列出逐项审查的公开文件；新放入工作区或源码目录的其他文件不会自动进入发行包。新增公开文件须先审查，再更新此清单。

导出前后检查密钥、令牌、个人主目录路径、运行配置、索引、日志、数据库、环境文件及符号链接；ZIP 条目逐项校验，源码清单附带 SHA-256。仅发行用的空白 Office 模板允许作为文档资源，其内部 XML 一并检查。桌面文件盒用户选中的目录、文件内容、书签、主题偏好和多屏位置不属于源码或 App 资源。

交付 App 另核对固定的程序与资源目录、资源许可及敏感路径；压缩包使用普通文件，不携带资源分叉或扩展属性。不发布整个工作区、Application Support、用户文稿、开发临时目录或发布私钥。

本地发布检查：

```sh
python3 Tests/test_publication_guard.py
python3 Scripts/export_source.py /tmp/WindowNest-source.zip
python3 Scripts/publication_guard.py --source-zip /tmp/WindowNest-source.zip --app /tmp/窗匣.app
```

检查针对实际待发布产物。手动添加文件或改动产物后须重新检查。不要用跳过断言的 Python 优化模式运行这些发布检查。
