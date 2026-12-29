import fs from 'node:fs/promises';
import { Workbook, SpreadsheetFile } from '@oai/artifact-tool';

const workbook = Workbook.create();
const detail = [];
const actions = [];
const sessions = [];
let session;
let block;
function day(id, name) {
  session = [id, null, 1, name, null];
  sessions.push(session);
  block = 0;
}
function add(name, scope, plan, regular, raw, options = {}) {
  const order = options.paired === 2 ? block : ++block;
  const [id, date, cycle, day] = session;
  actions.push([day, order, name, scope, plan || null, raw, options.note ?? null]);
  const prefix = [id, date, cycle, day, order, name, scope];
  const type = options.paired ? '配对组' : '普通组';
  for (const [index, [kg, reps, extra]] of regular.entries()) {
    detail.push([...prefix, index + 1, type, null, options.paired ?? null, kg, reps, extra ?? null]);
  }
  for (const [index, [kg, reps, extra]] of (options.drop ?? []).entries()) {
    detail.push([...prefix, regular.length + 1, options.dropType ?? '递减组', index + 1, null, kg, reps, extra ?? null]);
  }
}
const w = (kg, ...reps) => reps.map(rep => [kg, rep]);
const each = '每侧';
const total = '总重';
const unknown = '待确认';
const fail = '力竭，次数未记';
const missing = '该段重量和次数未记';
const drops = n => Array.from({length:n}, () => [null,null,missing]);

day('C01-01','胸');
add('上斜哑铃卧推','单只哑铃','',w(40,9,8,8,6),'40kg9.5-8-8-6',{note:'40 kg 为单只哑铃，辅助半次不计'});
add('下斜卧推',unknown,'',w(100,9,8,7),'100kg9,8,7递减组100kg7,60kg7,30kg12',{drop:[[100,7],[60,7],[30,12]]});
add('平板卧推',unknown,'',w(120,8,7),'120kg8,7，超级组120kg5,60kg5.40kg9',{drop:[[120,5],[60,5],[40,9]],dropType:'连续降重（原记超级组）'});
add('蝴蝶机夹胸',unknown,'',w(50,16,15,14),'50kg(全部带到16)16.15.14递减组50kg13,35kg16',{drop:[[50,13],[35,16]],note:'原注：全部带到16'});
add('对握推胸',unknown,'',w(70,9,9,9,9),'70kg9.9.9.9');
add('卷腹','自重','4组×20次',w(null,20,20,20,20),'4*20');

day('C01-02','背');
add('引体向上','自重／额外负重','4组×12次',[[0,8,'自重组，额外负重为 0'],...w(30,10,10,9)],'4*12 自重8，30kg10,10,9');
add('T杆划船',unknown,'3组×12次＋1递减组',w(40,14,13,12),'40kg14,13,12；递减组40kg12,20kg13,10kg16',{drop:[[40,12],[20,13],[10,16]]});
add('单边绳索下拉',each,'3组×12次',w(65,12,12),'全肩伸练背阔，极度控制，65kg12,12',{note:'原文只记了2组'});
add('半程硬拉',unknown,'4组×8次',w(120,8,7,6),'4*8 120kg 8.7.6',{note:'原文只记了3组'});
add('单边俯身哑铃划船',each,'3组×10次',w(30,16,18,16),'30kg16.18.16');
add('扭泰克对握下拉',unknown,'3组×12次＋1递减组',w(90,8,7,7),'90kg8.7.7，递减组90kg7,70kg6,50kg12',{drop:[[90,7],[70,6],[50,12]]});
add('高位下拉',unknown,'3组×12次',w(85,9,8,7),'85kg9.8.7');

day('C01-03','肩膀');
add('史密斯推肩',total,'',w(50,10,10,8),'总共50kg10,10,8.5递减组50kg8,30kg6,20kg6',{drop:[[50,8],[30,6],[20,6]],note:'辅助半次不计'});
add('侧平举',unknown,'',w(15,26,24,21),'15侧平举＋30杠铃提拉：26+20，24+22，21+20',{paired:1});
add('杠铃提拉',unknown,'',w(30,20,22,20),'15侧平举＋30杠铃提拉：26+20，24+22，21+20',{paired:2});
add('哑铃提拉',unknown,'',w(20,18,18,18),'20哑铃提拉＋12.5飞鸟：18+16，18+18，18+16',{paired:1});
add('飞鸟',unknown,'',w(12.5,16,18,16),'20哑铃提拉＋12.5飞鸟：18+16，18+18，18+16',{paired:2});
add('前平举',unknown,'',w(7.5,13,12,12),'7.5前平举＋15片斜前推：13+24，12+24，12+24',{paired:1});
add('斜前推','杠铃片重量','',w(15,24,24,24),'7.5前平举＋15片斜前推：13+24，12+24，12+24',{paired:2});
add('坐姿拉后束',unknown,'',w(50,14,14,14,14),'50kg14,14,14.14');
add('哑铃耸肩',unknown,'5组力竭',Array.from({length:5},()=>[20,null,fail]),'20kg力竭组5组');
add('卷腹','自重','4组×20次',w(null,20,20,20,20),'4*20');

day('C01-04','手臂');
add('上斜凳碎颅者',unknown,'3组',w(12.5,15,14,11),'12.5kg15+14,14+22.11+18',{paired:1,note:'配对动作均为12.5kg'});
add('窄距卧推',unknown,'3组',w(12.5,14,22,18),'12.5kg15+14,14+22.11+18',{paired:2});
add('俯身绳索前拉',unknown,'3组',w(50,9,9,9),'50kg9+60kg12，50kg9+60kg12，50kg9+60kg12',{paired:1});
add('直臂下压',unknown,'3组',w(60,12,12,12),'50kg9+60kg12，50kg9+60kg12，50kg9+60kg12',{paired:2});
add('短杠铃蜘蛛弯举',unknown,'3组',w(25,11,11,8),'25kg11.11.8+20kg14,12.12',{paired:1});
add('正握弯举',unknown,'3组',w(20,14,12,12),'25kg11.11.8+20kg14,12.12',{paired:2});
add('上斜凳仰卧弯举',unknown,'4组',w(12.5,12,12,14),'12.5kg12,12.14.',{note:'原文只记了3组'});
add('绳索弯举（肱肌）',unknown,'3组＋1递减组',w(35,16,14,12),'35kg16,14.12，递减组35kg12.25kg12.15kg14',{drop:[[35,12],[25,12],[15,14]]});
add('坐姿龙门架二头弯举',unknown,'',w(40,12,9,8),'超级顶峰收缩40kg12,9,8',{note:'超级顶峰收缩'});
add('卷腹','自重','4组×20次',w(null,20,20,20,20),'4*20');

day('C01-05','腿后侧');
add('单边保加利亚蹲',each,'3组×16次',w(25,16,16,16),'一边25kg3*16');
add('哑铃硬拉',unknown,'',[[30,11],...w(35,11,10,10)],'30kg11,35kg11,10,10');
add('腿弯举',unknown,'4组＋1递减组',[[45,9,'开始抽筋'],...w(40,10,9,9)],'45kg9（开始抽筋），40kg10.9.9，递减组40kg9.25kg12.10kg12',{drop:[[40,9],[25,12],[10,12]]});
add('腿屈伸',unknown,'5组×12次',w(80,12,11,10,9),'5*12，80kg12.11.10.9',{note:'原文只记了4组'});
add('臀桥',unknown,'',w(120,9,9,9),'120kg9.9.9');
add('内收',unknown,'4组×12次',[[105,12],[105,10],[90,11],[90,10]],'105kg12.10.90kg11.10');

day('C01-06','腿前侧');
add('哈克深蹲',each,'',w(85,16,14,12),'一边85kg16，14，12。递减组75kg12,50kg12,35kg12',{drop:[[75,12],[50,12],[35,12]]});
add('挂片腿屈伸',unknown,'',w(60,13,12,10),'60kg13.12.10＋一组五个重量递减组',{drop:drops(5)});
add('倒蹬',unknown,'',w(130,12),'130kg*12加一组递减组',{drop:[[null,null,'递减段数量、重量和次数未记，此行为占位']]});
add('腿弯举',unknown,'',w(70,12,12,12),'70kg12.12.12加一组三个重量递减组',{drop:drops(3)});
add('内收',unknown,'',w(80,10,10,10,10),'80kg10*4');
add('外扩',unknown,'',Array.from({length:3},()=>[80,null,fail]),'80kg力竭*3');

function summarize(rows) {
  const segments = rows.map(r => {
    const [kg, reps, note] = r.slice(11);
    if (reps === null) return note?.startsWith('力竭') ? `${kg} kg 力竭` : '未记';
    if (kg === null) return `${reps}次`;
    return `${kg === 0 ? '自重' : kg + ' kg'} × ${reps}`;
  });
  if (rows[0]?.[9] !== null) return segments.join(' → ');
  const same = rows.every(r => r[11] === rows[0][11] && r[12] !== null);
  if (!same) return segments.join('，');
  const reps = rows.map(r=>r[12]).join(' / ');
  return rows[0][11] === null ? reps + '次' : `${rows[0][11]} kg × ${reps}`;
}

const mobile = actions.map(([trainingDay, order, name, scope, , , remarks]) => {
  const sessionIndex = sessions.findIndex(r => r[3] === trainingDay);
  const rows = detail.filter(r => r[3] === trainingDay && r[5] === name);
  const regular = rows.filter(r => r[9] === null);
  const drop = rows.filter(r => r[9] !== null);
  const notes = [remarks, ...regular.map(r => r[13]).filter(n=>n && !n.startsWith('力竭') && !n.startsWith('自重组'))].filter(Boolean);
  const summary = [summarize(regular), drop.length ? drop[0][8] + ' ' + summarize(drop) : null].filter(Boolean).join('；');
  return [name, null, summary, scope, trainingDay, order, sessionIndex+1, null, 1, regular[0]?.[10] ?? null, notes.join('；') || null];
});

const sameAction = 'CurrentValue.[动作]=[动作],CurrentValue.[训练日]=[训练日]';
const previousSequence = `IF([场次序号]>0,IFERROR(MAX([训练动作].FILTER(AND(${sameAction},CurrentValue.[场次序号]<[场次序号],CurrentValue.[本次表现]!="")).[场次序号]),0),0)`;
const previousResult = `IF([上次场次序号]>0,[训练动作].FILTER(AND(${sameAction},CurrentValue.[场次序号]=[上次场次序号],CurrentValue.[本次表现]!="")).[本次表现].FIRST(),"")`;
const setup = [
  ['设置','内容'],
  ['飞书导入','以「训练动作」作为日常录入表，每场每个动作一行。表名保持为「训练动作」。'],
  ['数字字段','动作位、场次序号、循环、配对顺序、上次场次序号使用数字或返回数字的公式。日期设为日期。'],
  ['录入新场次','复制对应训练日的动作，新分配一个唯一场次序号，同场的所有动作共用该序号。清空本次表现和旧备注，按实际顺序填写。第1循环已用1至6。'],
  ['上次场次序号','在训练动作表新增「上次场次序号」公式字段，取当前场次之前做过同一动作的最近场次。'],
  ['公式 1','公式内容（从 IF 开始复制） '+previousSequence],
  ['上次表现','把「上次表现」设置为公式字段。需要区分不同器械时，在动作名称上注明型号，并保持历史名称一致。'],
  ['公式 2','公式内容（从 IF 开始复制） '+previousResult],
  ['手机录入','把动作、上次表现、本次表现放在最前面。上次场次序号可隐藏。筛选本次场次序号，按动作位排序。'],
  ['核对自动回查','复制胸日到场次7后，上斜卧推的上次表现应自动显示 40 kg × 9 / 8 / 8 / 6。动作位改动或本次未填时仍会显示。'],
  ['逐组统计','「训练组记录」保留首轮原始逐组数据，供后续精细统计。手机只填「训练动作」即可参考上次成绩，这两张表不会自动同步。'],
];

const guide = [
  ['使用场景','怎么记录或复盘'],
  ['开始一场训练','在「训练场次」新增日期、循环和训练日，给场次一个唯一编号。第1循环六场日期待补。'],
  ['填组记录','复制上一轮同训练日的记录，替换场次、日期和循环，清空旧成绩，再按实际顺序填动作位、重量和次数。'],
  ['器械被占用','动作名称保持一致。样例动作位沿用提供的清单顺序，下次按实际发生顺序填。'],
  ['统一重量口径','每侧、总重、器械读数和额外负重按原口径记录。不确定时填「待确认」。如换器械，在动作名称后加型号或在备注记下。'],
  ['普通组','同一场次同一动作每组一行，组号依次编号。自重引体的额外负重为0。一般自重动作重量可留空。'],
  ['配对组','两个动作各填一行，共用动作位和组号，配对顺序分别填1、2。每轮的两个动作可以分别比较。'],
  ['递减组','同一轮的不同重量共用组号，段号从1递增。例如下斜第4组有3段，组数统计仍计1组。'],
  ['次数未记','次数留空，并在备注填「力竭」或原因。计划组数写在「动作清单」，以实际记录为准。'],
  ['进步趋势','筛选同一训练日、动作、器械和重量口径。先对比同重量的首个普通组次数，再对比同重量的普通组总次数。'],
  ['动作顺序影响','同动作按动作位分组比较。卧推放第1个做和放第3个做时，可以查看同重量首组的次数差。'],
  ['组数与训练量','以场次＋动作＋组号统计完成组，同组递减段只计一次。可比情况下再汇总重量×次数，缺失数据跳过。'],
  ['飞书字段类型','训练日期用日期，循环、动作位、组号、段号、配对顺序、重量及次数用数字，其余先用文本或单选。'],
  ['样例来源','用户提供的六个训练日原始记录。动作清单保留原始写法和待核实项。'],
];

function addSheet(name, rows, widths, accent) {
  const sheet = workbook.worksheets.add(name);
  const used = sheet.getRangeByIndexes(0, 0, rows.length, widths.length);
  used.values = rows;
  used.format.font = {name:'Microsoft YaHei',size:10,color:'#243444'};
  used.format.verticalAlignment = 'center';
  used.format.rowHeight = 21;
  const header = sheet.getRangeByIndexes(0,0,1,widths.length);
  header.format.fill = accent;
  header.format.font = {name:'Microsoft YaHei',bold:true,color:'#FFFFFF',size:10};
  header.format.rowHeight = 28;
  for (const [i,width] of widths.entries()) {
    sheet.getRangeByIndexes(0,i,rows.length,1).format.columnWidthPx = width;
  }
  sheet.showGridLines = false;
  sheet.freezePanes.freezeRows(1);
  sheet.tabColor = accent;
  return sheet;
}
const mobileSheet = addSheet('训练动作',[
  ['动作','上次表现','本次表现','重量口径','训练日','动作位','场次序号','训练日期','循环','配对顺序','备注'],
  ...mobile
],[170,231,435,130,78,67,92,100,55,82,307],'#184D5D');
mobileSheet.getRange('H2:H'+(mobile.length+1)).setNumberFormat('yyyy-mm-dd');
mobileSheet.getRange('C2:C'+(mobile.length+1)).format.wrapText = true;
mobile.forEach((record, index) => {
  if (record[2].length > 48) {
    const row = index + 2;
    mobileSheet.getRange('A'+row+':K'+row).format.rowHeight = 36;
  }
});
addSheet('飞书配置',setup,[126,900],'#275B6B');
const configSheet = workbook.worksheets.getItem('飞书配置');
for (const row of [6,8]) {
  configSheet.getRange('B'+row).format.wrapText = true;
  configSheet.getRange('A'+row+':B'+row).format.rowHeight = 37;
}
const log = addSheet('训练组记录',[
  ['场次编号','训练日期','循环','训练日','动作位','动作','重量口径','组号','组类型','段号','配对顺序','重量（kg）','次数','备注'],
  ...detail
],[93,104,57,78,67,183,130,56,178,56,82,88,57,342],'#184D5D');
log.getRange('B2:B'+(detail.length+1)).setNumberFormat('yyyy-mm-dd');
const daySheet = addSheet('训练场次',[
  ['场次编号','训练日期','循环','训练日','场次备注'],
  ...sessions
],[103,107,71,108,350],'#275B6B');
daySheet.getRange('B2:B7').setNumberFormat('yyyy-mm-dd');
addSheet('动作清单',[
  ['训练日','清单动作位','动作','重量口径','计划','原始记录','待核实或备注'],
  ...actions
],[82,105,181,135,205,395,318],'#38576B');
addSheet('记录与复盘说明',guide,[133,760],'#38576B');

if (sessions.length !== 6 || actions.length !== 45) throw Error('动作或场次总数错误：'+actions.length);
if (mobile[0][2] !== '40 kg × 9 / 8 / 8 / 6' || mobile[0][3] !== '单只哑铃') throw Error('上斜卧推更正异常');
if (!mobile.find(r=>r[0]==='史密斯推肩')[2].startsWith('50 kg × 10 / 10 / 8')) throw Error('史密斯推肩更正异常');
if (mobile.find(r=>r[0]==='窄距卧推')[2] !== '12.5 kg × 14 / 22 / 18') throw Error('窄距卧推更正异常');
const down = detail.filter(r=>r[5]==='下斜卧推' && r[7]===4);
if (down.length !== 3 || down[2][11]!==30 || down[2][12]!==12) throw Error('下斜递减组异常');
const pair = detail.filter(r=>r[3]==='肩膀' && r[4]===2 && r[7]===1);
if (pair.length !== 2 || pair[0][12]!==26 || pair[1][12]!==20) throw Error('配对组异常');
workbook.recalculate();
const output = 'outputs/training-log';
await fs.mkdir(output,{recursive:true});
const file = await SpreadsheetFile.exportXlsx(workbook);
await file.save(output+'/健身训练记录模板.xlsx');
for (const [name,range] of [['训练动作','A1:G7'],['飞书配置','A1:B11'],['训练组记录','A1:N7'],['训练场次','A1:E7'],['动作清单','A1:G7'],['记录与复盘说明','A1:B14']]) {
  try {
    const img = await workbook.render({sheetName:name,range,scale:1});
    await fs.writeFile(output+'/'+name+'.png',new Uint8Array(await img.arrayBuffer()));
  } catch(e) { console.log('Render:',name,String(e)); }
}
console.log(JSON.stringify({sessions:sessions.length, actions:actions.length, detail:detail.length}));
