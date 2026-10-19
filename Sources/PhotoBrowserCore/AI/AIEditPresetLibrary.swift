import Foundation

/// 随包分发的玩法库。
///
/// 提示词按原文收录，只有带变量的几句改成了 `{{槽位}}` 的形式，默认值就是文章里的例子 ——
/// 所以什么都不改时，填出来的就是原文。真正的提示词一律以文章为准，别在这里顺手润色。
public enum AIEditPresetLibrary {

    public static func preset(id: String?) -> AIEditPreset? {
        guard let id else { return nil }
        return builtin.first { $0.id == id }
    }

    /// 打开工作台时默认选中的玩法。
    ///
    /// 刻意跳过两类：没有模板的（自由输入那格是空的，当默认会让工作台一打开就是一张白纸 ——
    /// 它排在列表最前面，用户想用自己会去点）和多图玩法（要一次给好几张，
    /// 跟「逐张处理」的队列模型不是一回事）。
    public static var defaultPreset: AIEditPreset {
        builtin.first { $0.hasTemplate && !$0.isMultiImage }
            ?? builtin.first { $0.hasTemplate }
            ?? builtin[0]
    }

    /// 随包分发的那些。用户自建的玩法在索引库里，由界面把两份合起来。
    public static let builtin: [AIEditPreset] = [
        // MARK: - 自由输入（没有预设）

        AIEditPreset(
            id: "free",
            name: "自由输入",
            group: .free,
            summary: "不给预设，自己写要怎么改",
            input: .single,
            compare: .auto,
            prompt: "",
            note: "不知道怎么写时，先挑一个玩法把提示词填出来，再改成自己想要的样子。"
        ),

        // MARK: - 一、基础玩法

        AIEditPreset(
            id: "clear-crowd",
            name: "消除背景游客",
            group: .basic,
            summary: "只把背景里的人和杂物去掉，画面其他部分不动",
            input: .single,
            compare: .wipe,
            slots: [
                .init(id: "target", label: "要消除的", placeholder: "其他人和杂物", defaultValue: "其他人和杂物")
            ],
            prompt: "保持图片画面完全不变，仅将背景中的{{target}}去掉。",
            note: "旅游照最容易踩的坑：照片哪哪都好，就败在背景。"
        ),

        AIEditPreset(
            id: "relight",
            name: "自动调光",
            group: .basic,
            summary: "以专业摄影师的角度，重调光线、色彩和清晰度",
            input: .single,
            compare: .wipe,
            prompt: "这张照片背景曝光太严重了，请以一个专业摄影师的身份，为这张图调一下光线、色彩和清晰度"
        ),

        AIEditPreset(
            id: "retouch",
            name: "专业美颜",
            group: .basic,
            summary: "按本人的脸型五官做自然修饰，保留辨识度",
            input: .single,
            compare: .wipe,
            prompt: "根据照片中人物的实际脸型、五官与气质，进行有针对性的美容美学优化，并直接呈现自然修饰后的效果：调整适合本人的发型、分缝与蓬松度，整理眉形，适度提亮眼下、均匀肤色、淡化痘印，改善唇部状态，必要时加入轻淡自然的妆容，让整体更协调、有精神。除此之外的一切全部不变",
            note: "「除此之外的一切全部不变」是这段的关键，别删。"
        ),

        // MARK: - 二、创意出片

        AIEditPreset(
            id: "clay-figure",
            name: "拍立得 3D 公仔",
            group: .creative,
            summary: "人物变 Q 版黏土公仔，站在一张被手拿着的拍立得里",
            input: .single,
            compare: .wipe,
            prompt: "根据图一，将照片中的人物转化为整体约 1:4 身高比例的 3D Q 版黏土风格角色公仔，公仔呈现全身，整体放置于一张拍立得照片中，并由一只手握持拍立得相纸。画面呈现人物从拍立得照片中突破边框、延伸进入现实世界的效果。背景与原图一致，延续拍立得中的背景，以 Q 版风格绘制，不需再有人物出现，仅作为角色背景的延伸，与照片原始场景一致"
        ),

        AIEditPreset(
            id: "postcard",
            name: "景点明信片",
            group: .creative,
            summary: "转成水彩插画，配复古旅行手账的明信片版式",
            input: .single,
            compare: .sideBySide,
            prompt: "将照片设计成复古旅行手账风明信片：保留原图主体与视角，转绘为清透的水彩插画，带自然晕染、纸张颗粒和不规则笔触边缘，柔和融入暖米白纸面。采用横版布局，右侧约 60% 区域放插画，插画略微收小，四周留出更宽的纸面，上下边缘保持呼吸感，笔触不要延伸至画布边缘。左侧疏朗排版：小编号、简短英文主题标题、LOCATION 与 DATE 标签及空白横线，底部放三枚从照片提取的手绘色块。标题用复古衬线字体，整体清新、舒展、有旅行收藏感。只输出明信片设计平面图，去除原图水印与界面元素。",
            note: "输出是横版明信片，比例和原图不同，所以只能并排对比。"
        ),

        AIEditPreset(
            id: "sticker",
            name: "画面主体转贴纸",
            group: .creative,
            summary: "只把最抢眼的主体变成手绘贴纸，其余保持原样",
            input: .single,
            compare: .wipe,
            slots: [
                .init(
                    id: "subject",
                    label: "主体",
                    placeholder: "最具辨识度的一座核心建筑",
                    defaultValue: "最具辨识度的一座核心建筑")
            ],
            prompt: "将照片中间「{{subject}}」，重绘成手绘旅行贴纸。只处理这一处，保留其轮廓、比例与标志性细节，使用粗黑手绘线条、明快平涂色块和少量复古印刷纹理，沿外轮廓添加连续的宽白色模切边。贴纸原位覆盖建筑，略微放大，避免原边缘外露。周围的一切则保持原照片效果，不添加文字，不将整张图插画化。",
            note: "这段是按建筑写的（后面还有「覆盖建筑」一句）；换成别的物体时，那一句也要一起改。"
        ),

        AIEditPreset(
            id: "suitcase",
            name: "旅游碎片行李箱",
            group: .creative,
            summary: "把整趟旅程的地标、风景、美食做成贴纸，贴进一只行李箱",
            input: AIEditPreset.Input(
                minimum: 2,
                maximum: 12,
                roleHint: "第 1 张是空行李箱底图，后面的是素材照片",
                roleTitles: ["底图", "素材"]),
            compare: .sideBySide,
            prompt: "以图一空行李箱为底图，提取图 2 至图 12 这 11 张照片中的代表性建筑、风景、美食等主体，保留辨识度，转绘成带白边水彩旅行贴纸，最后将这 11 张贴纸大小错落地贴在行李箱上下两面的内衬上，重点主体放大，其余元素自然穿插，排列紧凑但保留适当间隙。贴纸不越出内衬或跨过铰链。呈现真实纸质贴纸的平面拼贴效果，不直接粘贴矩形照片，不变成立体模型。",
            note: "文章里用了 12 张；最少 2 张（1 张底图 + 1 张素材）。提示词里的「图 2 至图 12」按素材张数改一下。"
        ),

        AIEditPreset(
            id: "travel-poster",
            name: "人物旅游海报",
            group: .creative,
            summary: "一张自拍加一个城市名，生成复古旅行拼贴海报",
            input: .single,
            compare: .sideBySide,
            slots: [
                .init(id: "city", label: "城市名", placeholder: "广州", defaultValue: "广州"),
                .init(id: "cityEn", label: "英文标题", placeholder: "GUANGZHOU", defaultValue: "GUANGZHOU")
            ],
            prompt: "以参考照片中的人物为主角，创作「{{city}}」主题的复古旅行拼贴海报，保留五官辨识度与自然神态。用醒目的「{{cityEn}}」复古粗体标题，搭配城市地标、街景、美食、地图、票据和邮戳，结合撕纸边缘、印刷颗粒与少量手写短句，构图丰富、层次清晰。以中性米白纸底搭配自然蓝绿与砖红，略微减少黄调，保留复古质感，避免整体泛黄，肤色自然。"
        ),

        // MARK: - 三、网感大片

        AIEditPreset(
            id: "concert",
            name: "演唱会氛围感",
            group: .social,
            summary: "人像加一张氛围参考，合成低视角的现场大片",
            input: AIEditPreset.Input(
                minimum: 2,
                maximum: 2,
                roleHint: "第 1 张是人像，第 2 张是氛围参考（彩带、灯光）",
                roleTitles: ["人像", "氛围参考"]),
            compare: .sideBySide,
            prompt: "在图一场景下，图一中的人物背对广角镜头，人物的位置偏向画面左边，右手拿着爱心形状的应援棒怼在镜头前并放大，低视角拍摄，人物不留侧脸。画面中的人物长发飘逸，要有风吹动的感觉，发丝间微发光，稍微仰视的拍摄角度，注意整体姿态有美感且协调，并且背景中要有图二的演出会彩带飘落，营造氛围感场景，让整体的光影结构和谐。",
            note: "人多的地方不好意思摆姿势时用：手里那张「到此一游」加上一张网上的氛围图就够了。"
        ),

        AIEditPreset(
            id: "food-bomb",
            name: "美食炸弹",
            group: .social,
            summary: "手里那道菜炸开，做出高速摄影的广告质感",
            input: .single,
            compare: .wipe,
            prompt: "保持图片完全不变，仅以人物手持怼在镜头前的食物或饮品为中心，制造超写实的腾空飞溅瞬间。根据原有内容自然表现：固体翻腾散开，液体形成舒展的飞溅弧面与细小液滴，配料随之悬浮。动势从容器内部向上、向外并朝镜头展开，突出近大远小的透视与扑面而来的冲击感。保持容器完整，不添加无关食材，不遮挡人物面部。材质、光线与阴影融入原照片，呈现高速摄影定格般的清晰细节与广告质感，避免卡通感。"
        ),

        AIEditPreset(
            id: "word-art",
            name: "指定物体转文字涂鸦",
            group: .social,
            summary: "把指定物体重绘成由单词拼出来的 ins 风涂鸦",
            input: .single,
            compare: .wipe,
            slots: [
                .init(id: "object1", label: "物体一", placeholder: "椅子", defaultValue: "椅子"),
                .init(id: "word1", label: "单词一", placeholder: "Chair", defaultValue: "Chair"),
                .init(id: "color1", label: "颜色一", placeholder: "白色", defaultValue: "白色"),
                .init(id: "object2", label: "物体二", placeholder: "椅子上的玩偶", defaultValue: "椅子上的玩偶"),
                .init(id: "word2", label: "单词二", placeholder: "Cat", defaultValue: "Cat"),
                .init(id: "color2", label: "颜色二", placeholder: "棕色", defaultValue: "棕色")
            ],
            prompt: "只修改图中「{{object1}}及其上的{{object2}}」两处：将这个「{{object1}}」变成由「{{word1}}」这个英文单词构成的彩色（用一种颜色：{{color1}}）手绘文字涂鸦，将「{{object2}}」变成由「{{word2}}」这个英文单词构成的彩色（用一种颜色：{{color2}}）手绘文字涂鸦，并且这些文字涂鸦要有质感一些。文字自上而下排列，笔画大胆拉伸、弯曲、嵌合。采用圆润粗笔画、略带抖动的白色描线对整体以及一些空缺的地方进行勾勒补充，文字与描线之间保持透明镂空，除了文字以外，不得出现其他带颜色的色块笔画。让文字本身配合白色手绘描线构成这两样东西的形状，而不是在物体上贴字，整体呈现 ins 风。",
            note: "默认值是文章里的椅子和猫玩偶，换别的东西就改这几个参数。"
        ),

        AIEditPreset(
            id: "annotation",
            name: "ins 风画面注释",
            group: .social,
            summary: "空白处加手写标题、小箭头和涂鸦，像亲手记的手账",
            input: .single,
            compare: .wipe,
            prompt: "为照片添加 ins 风手绘涂鸦排版，保留原照片内容、构图与真实质感。根据画面内容，在空白处添加醒目的白色手写标题和一句简短俏皮的文案，笔画圆润、略带不规则感。搭配少量手绘箭头、星星、闪光、弧线与呼应主题的小图案，以白色为主、其他颜色做点缀。文字与涂鸦自然穿插，活泼随性、疏朗有留白，像亲手记录的生活照片。避开人物面部与重要主体，不堆满装饰，不将照片转成插画，不添加水印。",
            note: "对清晰度不高、画面有点乱的照片特别有效 —— 它是在空白处加东西，不重绘内容。"
        ),
    ]
}
