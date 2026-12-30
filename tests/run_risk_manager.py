"""Offline C++17 harness. Extract validation and state transitions from the demo EA.
MT5 I/O, time, hashes and broker responses are simulated entirely in memory.
"""
from pathlib import Path
from tempfile import TemporaryDirectory
import re
import subprocess

if not __debug__:
    raise SystemExit("Assertions required")
code=(Path(__file__).resolve().parents[1]/'ea'/'VidarRiskManager.mq5').read_text(encoding="utf-8")
assert "input bool GestionDemo=false;" in code
assert "input long CUENTA=0;" in code and 'input string SERVIDOR="";' in code
assert code.count("ACCOUNT_TRADE_MODE)==ACCOUNT_TRADE_MODE_DEMO")==2
assert "ACCOUNT_TRADE_MODE_REAL" not in code
assert code.count("AccountInfoString(ACCOUNT_SERVER)==SERVIDOR")==2
assert code.count("AccountInfoInteger(ACCOUNT_LOGIN)==CUENTA")==2
assert "if(!restaurado && GestionDemo) Restaurar();" in code
assert "if(GestionDemo && !lista[i].armado)" in code
assert "if(!Permisos() || !Cumple(d,nueva))" in code
assert "HistorySelect(" in code and "DEAL_COMMISSION" in code and "DEAL_FEE" in code
assert "HistoryOrderSelect(" not in code and "FILE_COMMON" not in code
assert "const string UI=" in code and code.count('Arbol();')==1


def run_cpp(text):
    with TemporaryDirectory(prefix="vidar-sim-") as tmp:
        path=Path(tmp)/"test.cpp"
        path.write_text(text,encoding="utf-8")
        subprocess.run(["g++","-std=c++17","-Wall","-Wextra","-O1","-o","check",path.name],
                       cwd=tmp,check=True,timeout=60)
        subprocess.run([str(path.parent/"check")],cwd=tmp,check=True,timeout=20)


assert len(re.findall(r'\bOrderSend\s*\(',code))==1
assert set(re.findall(r'\bTRADE_ACTION_[A-Z_]+\b',code))=={'TRADE_ACTION_MODIFY','TRADE_ACTION_SLTP'}
assert not re.search(r'\b(CTrade|OrderSendAsync|WebRequest|SocketConnect|SignalSubscribe|SignalInfoSetInteger|SignalInfoSetDouble)\b|#\s*(include|import)',code)
pre=r'''
#include <iostream>
#include <string>
#include <cmath>
#include <cstdlib>
#include <cassert>
using std::string;
using ulong=unsigned long;
using datetime=long;
using ENUM_ORDER_TYPE=int;
using ENUM_ORDER_TYPE_TIME=int;
using ENUM_ORDER_TYPE_FILLING=int;
const int POSITION_TYPE_BUY=0,POSITION_TYPE_SELL=1,ORDER_TYPE_BUY_LIMIT=2,ORDER_TYPE_SELL_LIMIT=3,
 ORDER_TYPE_BUY_STOP=4,ORDER_TYPE_SELL_STOP=5,ORDER_TYPE_BUY_STOP_LIMIT=6,ORDER_TYPE_SELL_STOP_LIMIT=7,
 TRADE_ACTION_SLTP=6,TRADE_ACTION_MODIFY=7;
struct MqlTradeRequest{
  ulong order,position,position_by,magic;
  int action,type,type_time,type_filling;
  string symbol;
  double price,stoplimit,sl,tp,volume;
  datetime expiration;
};
#define ZeroMemory(a) a={}
#define MathAbs std::abs
#define MathRound std::round
#define MathIsValidNumber std::isfinite
int StringLen(string a){return int(a.size());}
int StringFind(string a,string b,int start=0){auto i=a.find(b,start);return i==string::npos?-1:int(i);}
string StringSubstr(string a,int start,int len=9999){return a.substr(start,len);}
double StringToDouble(string a){return std::stod(a);}
'''
core=code[code.index('struct Foto'):code.index('bool Identidad()')]+code[code.index('bool Permitido'):code.index('// Lectura actual')]
core+=code[code.index('bool CondicionValida'):code.index('string Cuando')]
tests=r'''
int ns=0;
void ok(bool cond){++ns;if(!cond){std::cerr<<"Fallo caso "<<ns<<"\n";std::exit(1);}}
int main(){
  Foto a={};a.posicion=true;a.ticket=123;a.simbolo="TEST";a.identidad=500;a.lado=0;
  a.volumen=1.5;a.precio=101.2;a.sl=98;a.tp=103;
  Datos d={};d.ticket=a.ticket;d.simbolo=a.simbolo;d.posicion=true;d.sl="99.50";d.tp="-";
  Reglas g={100.0,100.10,.05,.20,.10,2};
  double sl=0,tp=0;
  auto V=[&](){return Validar(a,g,d,sl,tp);};
  ok(V()=="OK" && sl==99.50 && tp==103);
  MqlTradeRequest q={};
  Construir(a,sl,tp,q);
  ok(Limitado(a,sl,tp,q) && q.action==TRADE_ACTION_SLTP && q.position==123 && q.order==0 && q.volume==0);
  q.position=124;ok(!Limitado(a,sl,tp,q));
  d.sl="-";d.tp="102";ok(V()=="OK" && sl==98 && tp==102);
  d.tp="-";ok(V()=="EMPTY");
  for(auto bad:{"0","-1","0.00","0e1","NaN","Inf","98.333","98,50","98..4",".12","98."," 99","99 ","099.1","1|2","-0"}){d.sl=bad;ok(V()=="BAD_LEVEL");}
  d.sl="98";ok(V()=="UNCHANGED");
  d.sl="99.99";ok(V()=="OFF_TICK");
  d.sl="99.95";ok(V()=="BAD_SL_DISTANCE");
  d.sl="100";ok(V()=="BAD_SL_DISTANCE");
  d.sl="99.8";ok(V()=="OK");
  d.tp="99.95";ok(V()=="BAD_TP_DISTANCE");d.tp="99";ok(V()=="INVERTED_LEVELS");
  d.tp="101";g.congelado=.21;ok(V()=="FROZEN_LEVEL");
  g.congelado=.10;d.ticket=124;ok(V()=="TARGET_CHANGED");
  d.ticket=123;d.simbolo="OTHER";ok(V()=="TARGET_CHANGED");
  d.simbolo="TEST";d.posicion=false;ok(V()=="TARGET_CHANGED");
  d.posicion=true;a.lado=1;d.sl="101";d.tp="99";ok(V()=="OK");
  d.sl="100";ok(V()=="BAD_SL_DISTANCE");
  a.sl=0;a.tp=0;d.sl="-";ok(V()=="OK" && sl==0 && tp==99);
  a.posicion=false;d.posicion=false;a.modoTiempo=2;a.vence=1888112233;a.llenado=2;a.inicial=a.volumen;a.magic=889;
  for(int side=2;side<=7;side++){
    a.lado=side;bool buy=(side%2==0);
    a.precio=(side==2 || side==5 || side==7)?96:104;
    a.limite=side<6?0:(buy?103:97);
    double base=a.limite>0?a.limite:a.precio;
    d.sl=std::to_string(int(base+(buy?-2:2)));d.tp=std::to_string(int(base+(buy?3:-3)));
    ok(V()=="OK");
    Construir(a,sl,tp,q);
    ok(Limitado(a,sl,tp,q) && q.action==TRADE_ACTION_MODIFY && q.order==a.ticket && q.position==0 && q.volume==0);
    ok(q.price==a.precio && q.stoplimit==a.limite && q.type==side && q.expiration==a.vence && q.type_filling==2);
    q.price+=.1;ok(!Limitado(a,sl,tp,q));q.price=a.precio;
    q.volume=1;ok(!Limitado(a,sl,tp,q));q.volume=0;
    q.expiration++;ok(!Limitado(a,sl,tp,q));
  }
  Foto b=a;ok(Igual(a,b));b.tp=1;ok(!Igual(a,b));b=a;b.volumen=.2;ok(!MismaBase(a,b));
  b=a;b.identidad++;ok(!MismaBase(a,b));b=a;b.vence++;ok(!MismaBase(a,b));
  d.condicion="BID_GE";d.umbral="100";ok(Cumple(d,g));d.umbral="100.05";ok(!Cumple(d,g));
  d.condicion="ASK_GE";ok(Cumple(d,g));d.condicion="BID_LE";ok(Cumple(d,g));
  d.condicion="ASK_LE";ok(!Cumple(d,g));d.umbral="100.10";ok(Cumple(d,g));
  d.umbral="100.02";ok(!CondicionValida(d,g));d.condicion="BAD";ok(!Cumple(d,g));
  d.condicion="NOW";d.umbral="-";ok(Cumple(d,g));
  a.posicion=true;a.lado=0;d.posicion=true;d.sl="101";d.tp="110";
  ok(Validar(a,g,d,sl,tp,true)=="OK");ok(V()=="BAD_SL_DISTANCE");
  g.bid=104;g.ask=104.05;ok(V()=="OK");
  std::cout<<ns<<" comprobaciones del código de validación y de construcción de solicitudes correctas\n";
}
'''

run_cpp(pre+core+tests)

def between(a,b):
    return code[code.index(a):code.index(b)]
tests=pre+core+between('struct Plan','string R(')
tests+="""
#include <map>
const int TRADE_RETCODE_DONE=10009;
struct MqlTradeCheckResult{int retcode;};
struct MqlTradeResult{int retcode,retcode_external;};
const string BASE="TEST_";
string R(string id){return BASE+id;}
std::map<string,double> globals;
std::map<string,string> files;
bool GlobalVariableGet(string k,double& vo){if(!globals.count(k))return false; vo=globals[k];return true;}
bool GlobalVariableCheck(string k){return globals.count(k)>0;}
void GlobalVariableDel(string k){globals.erase(k);}
long GlobalVariableSet(string k,double x){globals[k]=x;return 1;}
void GlobalVariablesFlush(){}
bool GlobalVariableSetOnCondition(string k,double value,double old){
   if(globals[k]!=old)return false;
   globals[k]=value;return true;
}
bool FileIsExist(string p){return files.count(p);}
bool FileMove(string a,int,string b,int){
   if(!FileIsExist(a)||FileIsExist(b))return false;
   files[b]=files[a];files.erase(a);return true;
}
string LeerArchivo(string p){return files.count(p)?files[p]:"";}
void Panel(){}
string DoubleToString(double x,int d){char b[100];snprintf(b,100,"%.*f",d,x);return string(b);}
string estado="";
bool Recibo(string id,string est,string detalle=""){estado=est; files[R(id)+".reply"]="VRM1|"+id+"|"+est+"|1800000000|"+detalle;return true;}
#include <vector>
#include <sstream>
std::vector<string> simbolos={"TEST"};
int ind;
int PositionsTotal(){return int(simbolos.size());}
ulong PositionGetTicket(int i){ind=i;return i+123;}
const int POSITION_SYMBOL=1;
bool PositionGetString(int,string& x){x=simbolos[ind];return true;}
string sesion="sesion",CUENTA="123",SERVIDOR="servidor";
int StringSplit(string s, char c, std::vector<string>& v){
   std::istringstream input(s);string part;
   while(std::getline(input,part,c))v.push_back(part);
   return int(v.size());
}
long StringToInteger(string s){return std::stol(s);}
bool Publicar(string name,string body){files[name]=body;return true;}
string Huella(string){return string(43,'a')+"=";}
bool PruebaInterna(){return true;}
string Indicadores(){return "";}
void Print(string){}
Foto actual;
Reglas mercado;
int sent=0,mode=0;
bool conectado=true,permisos=true;
bool GestionDemo=true, tester=false, demo=true, enabled=true;
const int ACCOUNT_TRADE_ALLOWED=1, ACCOUNT_TRADE_EXPERT=2, ACCOUNT_LOGIN=3, ACCOUNT_SERVER=4;
const int ACCOUNT_TRADE_MODE=5, ACCOUNT_TRADE_MODE_DEMO=0;
const int TERMINAL_CONNECTED=1, TERMINAL_TRADE_ALLOWED=2, MQL_TESTER=1, MQL_OPTIMIZATION=2, MQL_TRADE_ALLOWED=3;
bool IsStopped(){return false;}
long AccountInfoInteger(int field){
   if(field==ACCOUNT_LOGIN)return 123;
   if(field==ACCOUNT_TRADE_MODE)return demo?0:2;
   return permisos;
}
string AccountInfoString(int){return "servidor";}
bool MQLInfoInteger(int field){return field==MQL_TRADE_ALLOWED?enabled:tester;}
bool TerminalInfoInteger(int field){return field==TERMINAL_CONNECTED?conectado:permisos;}
""" + between("bool Identidad()", "bool Permitido").replace("==CUENTA","==std::stol(CUENTA)") + """
bool Leer(const Datos& d,Foto& f){f=actual;return conectado && d.ticket==f.ticket && d.simbolo==f.simbolo;}
bool Mercado(string,Reglas& g,bool=true){g=mercado;return conectado;}
bool OrderCheck(const MqlTradeRequest&,MqlTradeCheckResult &r){
   r.retcode=0;
   if(mode==2){r.retcode=10016;return false;}
   if(mode==3){actual.sl=94;}
   if(mode==4){mercado.bid=104;mercado.ask=104.1;}
   return true;
}
bool OrderSend(const MqlTradeRequest& q,MqlTradeResult& r){
   sent++;
   assert(q.action==TRADE_ACTION_SLTP && q.position==123 && q.sl==101 && q.tp==actual.tp && q.volume==0);
   assert(files.count(R(lista[0].d.id)+".spent") && globals[lista[0].clave]==0);
   r.retcode=(mode==1?10012:10009);r.retcode_external=0;
   if(mode==0){actual.sl=q.sl; actual.tp=q.tp;actual.actualizado++;}
   return mode!=1;
}
void Sleep(int){}
string BaseFoto(const Foto& f){return std::to_string(f.sl)+"-"+std::to_string(f.tp)+"-"+std::to_string(f.volumen)+"-"+std::to_string(f.identidad);}
"""
tests+=between('bool Analizar','struct Plan')+between('int Sitio','// Consumir antes')+between('void Atender','bool restaurado=false;')
tests=tests.replace('string p[];', 'std::vector<string> p;').replace('(string)d.ticket','std::to_string(d.ticket)').replace('(string)CUENTA','CUENTA')
tests+=between('bool Consumir','const string UI=')+between('void Terminar','void OnChartEvent')
tests+=between('void RevisarObjetivos','int OnInit()')
tests=tests.replace('(string)resultado.retcode_external','std::to_string(resultado.retcode_external)').replace('(string)resultado.retcode','std::to_string(resultado.retcode)').replace('(string)check.retcode','std::to_string(check.retcode)').replace('(string)lista[i].d.ticket','std::to_string(lista[i].d.ticket)')
tests=''.join([tests[:tests.index('void RevisarObjetivos')],'bool restaurado=true;\n',tests[tests.index('void RevisarObjetivos'):]])
tests+="""
void base(int m=0){
  mode=m;globals.clear();files.clear();conectado=true;permisos=true;sent=0;elegido=0;estado="";revisar=true;
  actual={};actual.ticket=123;actual.posicion=true;actual.simbolo="TEST";actual.lado=0;actual.volumen=1;
  actual.precio=101;actual.sl=95;actual.tp=112;actual.identidad=888;
  mercado={100,100.10,.01,.10,.01,2};
  Plan p={};p.d.id="nonce";p.d.ticket=123;p.d.tipo="PROPOSE";p.d.condicion="BID_GE";p.d.umbral="105";p.d.simbolo="TEST";
  p.d.sl="101";p.d.tp="-";p.d.posicion=true;p.clave="clave";p.foto=BaseFoto(actual);
  p.original="test";p.valores=Valores(actual,101,112,2);
  lista[0]=p;files["TEST_nonce.plan"]="test";
}
void cruzar(){
  mercado.bid=105;mercado.ask=105.1;
  for(int j=0;j<20;j++) Evaluar();
}
"""
tests+=r'''
string vistaId(24,'a'), propId(24,'b');
string encabezado(string id){return "VRM1|"+sesion+"|"+id+"|"+CUENTA+"|"+SERVIDOR+"|";}
void limpiar(){
   base(); simbolos={"TEST","OTHER"}; elegido=-1; revision=-1; files.clear();
   for(auto &p:lista) p=Plan{};
}
void leerBE(string nivel="105",string sym="TEST"){
   files[BASE+"request.txt"]=encabezado(vistaId)+"BE_REVIEW|P|-|"+sym+"|-|-|AUTO|"+nivel;
   Atender();assert(sent==0 && elegido==-1);
}
string propuesta(string id,string sl="101.00",string tp="-",string op="BID_GE",string nivel="105"){
   return encabezado(id)+"BE_PROPOSE|P|123|TEST|"+sl+"|"+tp+"|"+op+"|"+nivel+"|"+vistaId;
}
void prepararBE(string linea=""){
   files[BASE+"request.txt"]=linea.empty()?propuesta(propId):linea;
   Atender();assert(sent==0);
}
void probarBE(){
   limpiar();leerBE();
   assert(estado=="BE_PREVIEW" && files[R(vistaId)+".reply"].find("|123|TEST|BID_GE|105|101.00|95.00|112.00|")!=string::npos);
   assert(globals.empty() && files.count(R(vistaId)+".plan")==0);
   prepararBE();assert(estado=="AWAITING_OPERATOR" && !lista[0].armado && elegido==0 && globals.empty());
   assert(lista[0].d.origenBE==vistaId && lista[0].d.tp=="-" && lista[0].d.sl=="101.00");
   assert(files.count(R(vistaId)+".be_checked") && !files.count(R(vistaId)+".used"));
   Aceptar(0);assert(estado=="ARMED" && sent==0);cruzar();cruzar();
   assert(estado=="VERIFIED" && sent==1 && actual.sl==101 && actual.tp==112);
   limpiar();simbolos.clear();leerBE();assert(estado=="BE_NO_POSITION");
   limpiar();leerBE("105","TES");assert(estado=="BE_NO_POSITION");
   limpiar();simbolos.push_back("TEST");leerBE();assert(estado=="BE_AMBIGUOUS");
   limpiar();leerBE("100");assert(estado=="BE_REACHED");
   limpiar();leerBE("101");assert(estado=="BE_BAD_LEVEL");
   limpiar();leerBE("112");assert(estado=="BE_BAD_LEVEL");
   limpiar();leerBE("101.04");assert(estado=="BE_BAD_LEVEL");
   limpiar();leerBE("105.005");assert(estado=="BE_BAD_LEVEL");
   limpiar();mercado.paso=.05;leerBE("105.01");assert(estado=="BE_BAD_LEVEL");
   limpiar();actual.precio=101.013;leerBE();assert(estado=="BE_BAD_LEVEL");
   limpiar();actual.sl=102;leerBE();assert(estado=="BE_ALREADY_PROTECTED");
   limpiar();actual.sl=101;leerBE();assert(estado=="BE_ALREADY_PROTECTED");
   limpiar();actual.tp=0;leerBE();prepararBE();assert(estado=="AWAITING_OPERATOR" && lista[0].valores=="95.00|0.00|101.00|0.00");
   limpiar();actual.lado=1;actual.sl=108;actual.tp=91;leerBE("96");
   assert(estado=="BE_PREVIEW" && files[R(vistaId)+".reply"].find("|123|TEST|ASK_LE|96|101.00|108.00|91.00|")!=string::npos);
   prepararBE(propuesta(propId,"101.00","-","ASK_LE","96"));
   assert(estado=="AWAITING_OPERATOR" && lista[0].d.condicion=="ASK_LE");
   Aceptar(0);assert(estado=="ARMED" && !sent);mercado.bid=95.99;mercado.ask=96.04;Evaluar();assert(!sent);
   mercado.bid=95.90;mercado.ask=96;Evaluar();Evaluar();assert(sent==1 && estado=="VERIFIED" && actual.tp==91 && actual.sl==101);
   limpiar();actual.lado=1;actual.sl=99;actual.tp=91;leerBE("96");assert(estado=="BE_ALREADY_PROTECTED");
   limpiar();conectado=false;leerBE();assert(estado=="INVALID_SESSION");
   limpiar();leerBE();actual.identidad++;prepararBE();assert(estado=="BE_STALE_PREVIEW" && elegido==-1);
   limpiar();leerBE();actual.precio=102;prepararBE();assert(estado=="BE_STALE_PREVIEW");
   limpiar();leerBE();actual.tp=115;prepararBE();assert(estado=="BE_STALE_PREVIEW");
   limpiar();leerBE();actual.volumen=.35;prepararBE();assert(estado=="BE_STALE_PREVIEW");
   limpiar();leerBE();simbolos.push_back("TEST");prepararBE();assert(estado=="BE_STALE_PREVIEW");
   limpiar();leerBE();prepararBE();simbolos.push_back("TEST");Aceptar(0);assert(estado=="BE_STALE_PREVIEW" && sent==0);
   limpiar();leerBE();prepararBE();Terminar(0,"CANCELLED_BY_USER","");prepararBE(propuesta(string(24,'c')));assert(estado=="BE_STALE_PREVIEW");
   limpiar();leerBE();sesion="nueva";prepararBE();assert(estado=="BE_STALE_PREVIEW");
   limpiar();leerBE();prepararBE(propuesta(propId,"100.50"));assert(estado=="BE_STALE_PREVIEW");
   limpiar();leerBE();prepararBE(propuesta(propId,"101.00","115.00"));assert(estado=="INVALID");
   limpiar();leerBE();prepararBE(propuesta(propId,"101.00","-","NOW","-"));assert(estado=="INVALID");
   limpiar();leerBE();prepararBE(propuesta(propId,"101.00","-","BID_GE","106"));assert(estado=="BE_STALE_PREVIEW");
   limpiar();leerBE();files[R(vistaId)+".reply"]+="x";prepararBE();assert(estado=="BE_STALE_PREVIEW");
   limpiar();leerBE();prepararBE();actual.sl=94;Aceptar(0);assert(estado=="STALE_TARGET" && !sent);
   limpiar();leerBE();prepararBE();Aceptar(0);actual.tp=117;cruzar();assert(!sent && estado=="STALE_TARGET");
   limpiar();leerBE();prepararBE();permisos=false;Aceptar(0);assert(!lista[0].armado && !sent);
   limpiar();leerBE();prepararBE();mercado.bid=105;mercado.ask=105.1;Aceptar(0);assert(!lista[0].armado && !sent);
   limpiar();Datos d={};assert(Analizar(encabezado(propId)+"PROPOSE|O|123|TEST|95|-|ASK_LE|101",d,false) && d.origenBE=="" && !d.posicion);
   assert(!Analizar(propuesta(propId)+"|extra",d,false));
   assert(!Analizar("",d,false));
   std::cout<<"BE por símbolo: compra, venta, unicidad, tolerancias, estados obsoletos, protección, confirmación y un único intento simulados OK\n";
}
'''
tests+="""
int main(){
  base(); assert(Permisos());
  demo=false; assert(!Identidad() && !Permisos()); demo=true;
  tester=true; assert(!Identidad()); tester=false;
  CUENTA="987"; assert(!Identidad()); CUENTA="123";
  SERVIDOR="other"; assert(!Identidad()); SERVIDOR="servidor";
  enabled=false; assert(!Permisos()); enabled=true;
  GestionDemo=false; assert(!Permisos());
  limpiar(); leerBE(); assert(estado=="BE_PREVIEW");
  prepararBE(); assert(estado=="READ_ONLY" && elegido==-1 && !sent && globals.empty());
  base(); Aceptar(0); cruzar(); assert(!sent && !lista[0].armado);
  GestionDemo=true;
  probarBE();
  base();cruzar();assert(sent==0);
  Aceptar(0);assert(sent==0 && !lista[0].armado);
  base();Aceptar(0);assert(estado=="ARMED");
  for(int j=0;j<130000;j++)Evaluar();
  assert(sent==0 && estado=="ARMED");cruzar();
  assert(sent==1 && estado=="VERIFIED" && actual.tp==112 && actual.sl==101);
  base();Aceptar(0);Terminar(0,"CANCELLED_BY_USER","");cruzar();assert(sent==0);
  base();Aceptar(0);actual.sl=94;cruzar();assert(sent==0 && estado=="STALE_TARGET");
  base();Aceptar(0);actual.identidad++;cruzar();assert(sent==0 && estado=="STALE_TARGET");
  base();Aceptar(0);permisos=false;cruzar();assert(sent==0 && estado=="BLOCKED_OR_CHANGED");
  base();Aceptar(0);files["TEST_nonce.plan"]="other";cruzar();assert(sent==0 && estado=="RESERVATION_FAILED");
  base();Aceptar(0);conectado=false;cruzar();assert(sent==0);
  conectado=true;cruzar();assert(sent==1);
  base(1);Aceptar(0);cruzar();assert(sent==1 && estado=="NOT_CONFIRMED");
  base(2);Aceptar(0);cruzar();assert(sent==0 && estado=="CHECK_10016");
  base(3);Aceptar(0);cruzar();assert(sent==0 && estado=="STALE_TARGET");
  base(4);Aceptar(0);cruzar();assert(sent==0 && estado=="CONDITION_CHANGED");
  base(5);Aceptar(0);cruzar();assert(sent==1 && estado=="NOT_CONFIRMED");
  base();Aceptar(0);globals["clave"]=0;cruzar();assert(sent==0 && estado=="MISSING_APPROVAL");
  base();lista[0].d.condicion="NOW";lista[0].d.umbral="-";mercado.bid=105;mercado.ask=105.1;
  Aceptar(0);cruzar();assert(sent==1 && estado=="VERIFIED");
  std::cout<<"Autorización, espera prolongada, cruce único, rechazo, cancelación, cambio de ticket, reconexión, respuesta incierta y envío inmediato verificados en simulación\\n";
}
"""

run_cpp(tests)
