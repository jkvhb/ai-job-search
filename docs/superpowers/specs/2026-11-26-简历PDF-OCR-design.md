# 简历 PDF 的 OCR（扫描件也能识别）—— 设计

日期：2026-11-26 ｜ 状态：**已实现并验证**（真 Kimi 端到端 12.3 s / 157 字；见验收报告 §十一）｜ 关联：`pdftext.py`、`llm.py`、`app.py` 的 `POST /api/resumes/pdf`、`web/index.html`

## 1. 为什么做（有证据，不是猜）

真实事件日志（`data/profiles/default/logs/events.jsonl`）：

```
2026-11-26 21:20:54  resume.pdf_rejected
  error: 这份 PDF 里抽不出文字（这份 PDF 里没有任何可抽取的文字）—— 多半是图片版 / 扫描件
```

用户上传的简历 PDF 是**图片版**（页面就是一张图）。当前实现只做"抽文字"，
所以正确拒绝 —— 但对用户来说就是"识别不出来"。本设计补上 OCR。

## 2. 目标 / 非目标

**目标**：图片版简历 PDF 也能读出文字 → 填进编辑区 → 用户核对/修改 → 照旧保存为 `.md`。

**非目标**：
- 不做版面还原（表格/分栏可能串行）；
- 不支持 JBIG2 / CCITT / JPEG2000 压缩的扫描件（**明确拒绝并说格式名**，不猜）；
- 不引入任何第三方 OCR（保持零依赖）；
- 不改 `POST /api/resumes` 契约、不改版本库。

## 3. 策略（已定）

1. **先本地抽文字**（零成本）；`strip()` 后 **≥ 40 字符** ⇒ 直接用，**一次模型都不调**（`ocr: false`）。
2. 否则走 OCR：
   - 视觉 Key 未配置 ⇒ **400**，说清去「⚙️ 设置」填 Kimi（`kimi-k2.6`）；
   - 从 PDF 里取**每页最大的一张嵌入图**（最多 **10 页**），逐页调 `llm.ocr_resume_image()`；
   - 单页失败 ⇒ 记 warning 继续；**全部失败 ⇒ 500**（这次不写任何东西）；
   - 超过 10 页 ⇒ 只识别前 10 页，并在 warnings 里如实说"第 11 页起没有识别"。
3. 返回的 `text` 就是 OCR 拼接结果；界面提示"扫描件：OCR 可能有错字，保存前请核对"。

## 4. 接口

### 4.1 `pdftext.py`

```python
PageImage = namedtuple("PageImage", "page mime data")      # page 从 1 起，mime = image/jpeg|image/png

def extract_text(data, *, max_pages=50, tolerate_empty=False) -> PdfText
    # tolerate_empty=True：抽不到文字**不抛**，返回 text=""（给 OCR 兜底用）；其它错误照旧抛

def extract_page_images(data, *, max_pages=10) -> (list[PageImage], list[str] warnings)
    # 只读；每页取面积最大的一张图；不支持的压缩格式 → 跳过 + warning（说清第几页、什么格式）
```

**支持矩阵**（`_image_payload`）：

| PDF 图像编码 | 处理 | 备注 |
|---|---|---|
| `DCTDecode`（JPEG） | 原样取出，`image/jpeg` | 扫描件最常见；不解码、不重编码 |
| `FlateDecode` + 8bpc + DeviceRGB/DeviceGray，无 predictor | 现场拼 PNG（每行 filter=0） | `zlib.compress`；`SMask` 忽略并 warning |
| `JPXDecode` / `CCITTFaxDecode` / `JBIG2Decode` | **跳过 + warning**（点名格式） | 解码器要第三方库，明确拒绝 |
| 其它（1bpc / CMYK / 带 predictor） | 跳过 + warning | 同上 |

**限额**：单图 ≤ 4 MB、整份图片总量 ≤ 16 MB（超了跳过并 warning）；页数 ≤ 10（超出截断 + warning）。
**归一化**：`/XObject` 可以是 Form XObject 里套 Image（深度 ≤ 2）——扫描件常这样包一层。

### 4.2 `llm.py`

```python
RESUME_OCR_HINT = ("这是一页简历。请逐字转录页面上的全部文字，保留原有的分段、项目符号与顺序；"
                   "不要总结、不要补充、不要提页码。只输出转录的文字。")

def ocr_resume_image(image_data_url, cfg):
    return ocr_image(image_data_url, cfg, prompt=RESUME_OCR_HINT)
```

`ocr_image(image_data_url, cfg, prompt=None)`：`prompt` 为空时**行为与现在完全一致**（JD 截图那条路不变）。

### 4.3 路由 `POST /api/resumes/pdf`（响应新增两个键）

```
200 {ok:true, name, text, pages, chars, warnings, ocr:false}
200 {ok:true, name, text, pages, chars, warnings, ocr:true, ocr_pages:N}
```

| 情形 | 码 | 人话要点 |
|---|---|---|
| 文字够用 | 200 | 与今天完全一致（不调模型） |
| 扫描件 + 没配 Kimi Key | 400 | 「这是扫描件，需要 OCR：去设置填 Kimi 的 Key（模型名 `kimi-k2.6`）」 |
| 扫描件 + 没有可用页面图（不支持格式） | 400 | 原话 + 「（第 N 页图片格式不支持：CCITTFax）」 |
| OCR 全部页失败 | 500 | 「OCR 失败：…（这次没有写入任何内容）」+ 日志 `resume.pdf_ocr_error` |
| OCR 部分页失败 | 200 | `warnings` 里逐页点名 |

日志：`resume.pdf_ocr`（pages/chars/ms/failed）、失败时 `resume.pdf_ocr_error`。

## 5. 前端（`web/index.html`）

`rsApplyPdfText()`：`r.ocr` 为真时，hint 改成
「已用 OCR 识别 N 页 / M 字符（扫描件，可能有错字 —— 保存前请核对）」，其余流程**一个字不改**
（仍是"填进编辑区 → 你改 → 点保存 → 落成 `<名字>.md`"）。

## 6. 测试（先红后绿）

**`tests/test_pdftext.py`（+6）**：JPEG 原样（字节完全一致）/ Flate RGB → 合法 PNG（签名 + IHDR 宽高）/
Form XObject 包一层 / CCITT → warning 点名 + 跳过 / 11 页只给 10 页 + warning / 无图 → 空列表。

**`tests/test_app.py`（+7）**：扫描件 → OCR 成功（`ocr:true`、`ocr_pages`、文本拼接）/
电子版 → **模型零调用** / 没 Key → 400 / 全失败 → 500 且盘上不多文件 / 部分失败 → warnings /
超 10 页 → 只调 10 次 + warning / 数字人（`pages` 仍是 PDF 页数）。

**前端探针（+1）**：`ocr:true` 时 hint 含「OCR」，`ocr:false` 时不含。

**变异（临时副本）**：① 去掉"文字够用"阈值 ⇒ 电子版也会调模型（用例红）；
② 去掉 Key 检查 ⇒ 没 Key 时不是 400；③ 去掉页数上限 ⇒ 调 11 次。

## 7. 边界（会写进 README / 新手引导）

- 扫描件识别**不保证零错字**（模型 OCR 的固有限制），界面明写、以编辑区里的文字为准；
- **10 页**上限（简历够了；超出的页会在 warnings 里点名）；
- 不支持的压缩格式（JBIG2/CCITT/JPX）明确拒绝 —— 宁可说"读不了"，也不返回乱码；
- 每次识别消耗**你自己的 Kimi 额度**（每页一次调用）。

## 8. 回滚

删除 `extract_page_images`、路由里的 OCR 分支、`ocr_resume_image`、前端那一行提示；
`POST /api/resumes` 与 `pdftext.extract_text` 的默认行为都不变 ⇒ 回到今天的状态，无数据迁移。
