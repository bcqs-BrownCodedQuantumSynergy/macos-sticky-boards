# Occupational Board Templates

Ready-to-use multi-board presets for different roles. Every template is built directly into the **Board Settings** picker inside Sticky Boards; the same definitions live here as standalone JSON files for sharing or community pull requests.

## Included Presets

| ID | Role (EN) | Role (中文) | Boards (EN) | Boards (中文) | Palette |
| --- | --- | --- | --- | --- | --- |
| `general` | General Focus | 通用效率 | Deep Work / Focus Projects / Everyday | 深度工作 / 重点推进 / 日常事务 | Purple / Blue / Green |
| `academic` | Faculty Researcher | 高校教师 | Research / Policy Briefs / Admin Duties | 理论研究 / 政策研究 / 日常事务 | Purple / Blue / Green |
| `engineer` | Software Engineer | 程序员 | Engineering / Code Review / Operations | 深度研发 / 评审联调 / 运维日常 | Teal / Blue / Slate |
| `student` | Graduate Student | 硕博学生 | Thesis / Coursework / Campus Life | 学位论文 / 课程实验 / 校园日常 | Purple / Amber / Green |
| `product` | Product Manager | 产品经理 | Strategy / Delivery / Team Rhythm | 产品规划 / 需求推进 / 团队协作 | Blue / Coral / Green |
| `creator` | Independent Creator | 独立创作者 | Creation / Editorial / Publishing | 内容创作 / 选题策划 / 发布运营 | Coral / Amber / Teal |
| `operations` | Operations Lead | 运营管理 | Initiatives / Follow-Up / Routine Ops | 战略项目 / 跨组跟进 / 例行事务 | Blue / Amber / Slate |

## Importing a Template

1. Open Sticky Boards → `…` menu → **职业模板 · 板块设置…**.
2. Click any built-in role chip, or click **导入 JSON…** to load any file under `templates/en/` or `templates/zh-CN/`.
3. Optional: enable starter project import to append suggested projects into Board 1 without deleting existing local projects.
4. Click **保存**. Existing tasks, subtasks, completion history remain untouched.

## Contributing a New Role Template

Add matching JSON files under `templates/en/<role>.json` alongside `templates/zh-CN/<role>.json` using valid color keys (`purple`, `blue`, `green`, `amber`, `coral`, `teal`, `slate`), then run `./scripts/check.sh` to validate every template file.
