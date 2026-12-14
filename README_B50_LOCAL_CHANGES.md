# B50本地数据源实现总结

## 修改内容

已成功将B50页面的数据源从API改为基于本地JSON文件，实现了根据`is_new`字段区分B15和B35的功能。

## 主要修改

### 1. 新增 `LocalB50Service` 服务类
- **文件**: `lib/services/local_b50_service.dart`
- **功能**: 
  - 从`user_records.json`读取用户成绩记录
  - 从`song_data.json`读取歌曲基础信息
  - 根据歌曲的`basic_info.is_new`字段区分新歌(B15)和旧歌(B35)
  - 计算DX Rating并生成排序后的B50数据

### 2. 修改 `B50Page` 页面
- **文件**: `lib/page/b50_page.dart`
- **改动**:
  - 添加`useLocalData`参数控制数据源
  - 支持从本地生成B50数据或使用传入的API数据
  - 更新页面标题区分本地和API数据
  - 改进错误处理和数据验证

### 3. 修改 `ProfilePage` 页面
- **文件**: `lib/page/profile_page.dart`
- **改动**:
  - 添加"本地B50成绩"按钮
  - 实现`_queryLocalB50()`方法
  - 添加独立的加载状态管理

## 数据流程

### 本地B50生成流程
1. 读取`user_records.json`（用户成绩记录）
2. 读取`song_data.json`（歌曲信息，包含`is_new`字段）
3. 为每个成绩记录：
   - 根据`song_id`查找对应歌曲信息
   - 获取歌曲的`basic_info.is_new`字段
   - 计算DX Rating值
4. 按DX Rating排序所有成绩
5. 分离为两个列表：
   - **B15**: `is_new = true`的前15个成绩（新歌）
   - **B35**: `is_new = false`的前35个成绩（旧歌）
6. 计算总Rating并返回结构化数据

### 数据结构示例

#### 输入数据示例
```json
// user_records.json
[
  {
    "achievements": 101.0,
    "ds": 13.7,
    "song_id": "11466",
    "title": "群青シグナル",
    "type": "DX",
    "level_label": "Master",
    // ... 其他字段
  }
]

// song_data.json  
[
  {
    "id": "11466",
    "title": "群青シグナル",
    "basic_info": {
      "title": "群青シグナル",
      "artist": "テヅカ feat. 獅子神レオナ",
      "is_new": true  // 关键字段：区分新旧歌曲
    }
  }
]
```

#### 输出数据示例
```json
{
  "rating": 15932,
  "charts": {
    "dx": [/* B15数据，is_new=true的歌曲 */],
    "sd": [/* B35数据，is_new=false的歌曲 */]
  }
}
```

## 使用方法

1. **前置条件**: 确保本地存在以下文件：
   - `{AppDocuments}/user_records.json` - 用户成绩记录
   - `{AppDocuments}/song_data.json` - 歌曲信息数据

2. **操作步骤**:
   - 在Profile页面点击"从水鱼同步成绩"获取最新成绩数据
   - 点击"本地B50成绩"按钮查看基于本地数据的B50

3. **页面标识**:
   - 使用本地数据时页面标题显示为"本地B50成绩"
   - 使用API数据时页面标题显示为"B50成绩"

## 技术特点

- **双数据源支持**: 同时支持API和本地数据源
- **自动排序**: 按DX Rating自动排序
- **容错处理**: 完善的错误处理和数据验证
- **性能优化**: 避免重复API调用，使用本地缓存
- **调试支持**: 完整的调试输出用于追踪数据处理过程

## 注意事项

- B15/B35的区分完全基于`song_data.json`中的`is_new`字段
- 本地数据需要定期同步以保持最新状态
- 如果本地文件不存在或数据异常，会显示相应错误信息
